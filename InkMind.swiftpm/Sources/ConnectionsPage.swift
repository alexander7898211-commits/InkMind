import SwiftUI

private struct QuoteRef: Identifiable {
    let id: UUID
    let book: Book
    let section: Int
    let offset: Int
    let text: String
    let keys: Set<String>

    static func load(_ books: [Book]) -> [QuoteRef] {
        var list = [QuoteRef]()
        for book in books {
            if Task.isCancelled { break }
            autoreleasepool {
                let url = book.folder.appendingPathComponent("margins.json")
                guard let bytes = try? Data(contentsOf:url),
                      let items = try? JSONDecoder().decode([Annotation].self,from:bytes) else { return }
                for mark in items.reversed() where mark.isQuotation {
                    let quote = mark.quote.trimmingCharacters(in:.whitespacesAndNewlines)
                    if quote.isEmpty { continue }
                    list.append(QuoteRef(id:mark.id,book:book,section:mark.section,offset:mark.range.location,
                                         text:quote,keys:TopicMatch.keys(quote)))
                }
            }
        }
        return list
    }
}

private struct Parallel: Identifiable {
    let quote: QuoteRef
    let shared: [String]
    var id: UUID { quote.id }
    var score: Int { shared.count + 3 * shared.filter { $0.hasPrefix("• ") }.count }
    var caption: String {
        if shared.isEmpty { return "Сопоставить вручную" }
        return shared.prefix(4).map { $0.hasPrefix("• ") ? String($0.dropFirst(2)) : $0 + ($0.count == 6 ? "…" : "") }
            .joined(separator:" · ")
    }
}

struct ConnectionsPage: View {
    @ObservedObject var library: Library
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @State private var quotes = [QuoteRef]()
    @State private var loaded = false
    @State private var focus:UUID?
    @State private var topic:String?
    @State private var chosen: QuoteRef?
    @State private var pairs = [Parallel]()
    @State private var showAll = false
    @State private var search = ""
    @State private var material: ReadingMaterial?
    @State private var reading: Book?
    @State private var revision = UUID()
    private var filtered: [QuoteRef] {
        quotes.filter { search.isEmpty || ($0.book.title + " " + $0.text).localizedCaseInsensitiveContains(search) }
    }
    private var visible: [Parallel] { showAll ? pairs : pairs.filter { !$0.shared.isEmpty } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    if !loaded { ProgressView() }
                    else if let chosen {
                        Button { self.chosen = nil } label: { Label("Ко всем цитатам",systemImage:"chevron.left") }
                        comparison(chosen)
                        HStack(spacing:16) {
                            Button("Открыть в книге") { open(chosen) }
                            if InferenceMode.enabled {
                                Button("Разобрать цитату") { material = ReadingMaterial(title:"Цитата",text:chosen.text) }
                            }
                        }.buttonStyle(.bordered)
                        Hairline()
                        Text("В других книгах").font(.system(.title2,design:.serif))
                        Toggle("Показать и без совпадений",isOn:$showAll)
                        if visible.isEmpty {
                            Text(pairs.isEmpty ? "Отметьте хотя бы одну цитату в другой книге." :
                                "Общих слов или тем пока нет. Включите все цитаты и выберите пару вручную.")
                                .foregroundStyle(.secondary)
                        }
                        LazyVStack(alignment:.leading,spacing:15) {
                            ForEach(visible) { pair in
                                Label(pair.caption,systemImage:"link").font(.subheadline)
                                    .foregroundStyle(InkColor.seal.display(paper))
                                quotation(pair.quote)
                                HStack(spacing:16) {
                                    Button("Открыть в книге") { open(pair.quote) }
                                    if InferenceMode.enabled {
                                        Button("Сопоставить") {
                                            material = ReadingMaterial(title:"Две цитаты",
                                                text:"1. «\(chosen.text)»\n\n2. «\(pair.quote.text)»",comparison:true)
                                        }
                                    }
                                }.buttonStyle(.bordered)
                                Hairline()
                            }
                        }
                    } else {
                        overview
                        Text("Выберите цитату. InkMind подберёт в других книгах заметки с общими словами и темами. Поиск работает на iPad.")
                            .foregroundStyle(.secondary).font(.subheadline)
                        TextField("Поиск по тексту или названию книги",text:$search).textFieldStyle(.roundedBorder)
                        if quotes.isEmpty {
                            ContentUnavailableView("Здесь встретятся ваши книги",systemImage:"books.vertical",
                                description:Text("Нарисуйте сердечко, выделите текст маркером или подчеркните фразу в двух книгах."))
                        } else {
                            LazyVGrid(columns:[GridItem(.adaptive(minimum:228,maximum:380),spacing:16,alignment:.top)],spacing:16) {
                                ForEach(filtered.filter { topic == nil || $0.keys.contains(topic ?? "") }) { quote in
                                    Button { select(quote) } label: { panel(quote,compact:true) }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }.frame(maxWidth:840,alignment:.leading).padding(25)
            }.id(chosen?.id).background(PaperStock(paper:paper).ignoresSafeArea()).navigationTitle("Связи между книгами")
        }.printed(on:paper,shade:shade)
            .sheet(item:$material) { BookAnalysis(source:$0) }
            .fullScreenCover(item:$reading,onDismiss:{ revision = UUID() }) { Reader(book:$0) }
            .task(id:revision) {
                let books = library.books
                let work = Task.detached(priority:.utility) { QuoteRef.load(books) }
                let loadedQuotes = await withTaskCancellationHandler(operation:{ await work.value },onCancel:{ work.cancel() })
                guard !Task.isCancelled else { return }
                quotes = loadedQuotes
                if let current = chosen, let fresh = quotes.first(where:{ $0.id == current.id }) { select(fresh) }
                else { chosen = nil }
                loaded = true
            }
    }

    private func select(_ quote: QuoteRef) {
        focus=nil
        chosen = quote
        showAll = false
        let other = quotes.filter { $0.book.id != quote.book.id }
        pairs = other.map { Parallel(quote:$0,shared:TopicMatch.shared($0.keys,quote.keys)) }
            .sorted { $0.score > $1.score }
    }

    private var topics:[String] {
        var index=[String:Set<UUID>]()
        for ref in quotes {for term in ref.keys { index[term,default:[]].insert(ref.book.id) }}
        return index.keys.filter { (index[$0]?.count ?? 0)>1 }.sorted {
            let a=index[$0]?.count ?? 0,b=index[$1]?.count ?? 0
            return a==b ? $0<$1 : a>b
        }
    }
    private var overview:some View {
        let common=topics
        return VStack(alignment:.leading,spacing:17) {
            HStack {
                stat("Книг",Set(quotes.map{$0.book.id}).count)
                stat("Цитат",quotes.count)
                stat("Общих тем и слов",common.count)
            }
            if !common.isEmpty {
                ScrollView(.horizontal,showsIndicators:false){
                    HStack {
                        Button("Все"){topic=nil}.buttonStyle(.bordered)
                        ForEach(Array(common.prefix(16)),id:\.self) { name in
                            Button {topic = topic==name ? nil:name} label:{
                                Text(name).font(.footnote).padding(.horizontal,11).frame(height:34)
                                    .foregroundStyle(topic==name ? paper.color:paper.print)
                                    .background(topic==name ? paper.print:paper.print.opacity(0.07),in:Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.padding(19).overlay(RoundedRectangle(cornerRadius:10).stroke(paper.print.opacity(0.22)))
    }
    private func stat(_ name:String,_ count:Int)->some View {
        VStack(alignment:.leading) {
            Text(String(count)).font(.system(.largeTitle,design:.serif))
            Text(name).font(.caption)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func panel(_ ref:QuoteRef,compact:Bool)->some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Cover(book:ref.book).frame(width:40,height:56)
                VStack(alignment:.leading,spacing:3) {
                    Text(ref.book.title).font(.headline).lineLimit(2)
                    Text(ref.book.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            Hairline()
            Text("«\(ref.text)»").font(.system(.body,design:.serif)).lineSpacing(3)
                .lineLimit(compact ? 5:nil).frame(maxWidth:.infinity,minHeight:compact ? 105:60,alignment:.topLeading)
        }.multilineTextAlignment(.leading).padding(16).background(paper.color,in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(paper.print.opacity(0.24)))
            .shadow(color:.black.opacity(0.08),radius:3,y:3)
    }
    private func comparison(_ ref:QuoteRef)->some View {
        let match = visible.first(where:{$0.id==focus}) ?? visible.first
        return VStack(spacing:16) {
            if let match {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack {
                        ForEach(visible) { pair in
                            Button {focus=pair.id} label:{
                                Text(pair.quote.book.title).font(.footnote).lineLimit(1).padding(10)
                                    .foregroundStyle(pair.id==match.id ? paper.color:paper.print)
                                    .background(pair.id==match.id ? paper.print:paper.color,in:RoundedRectangle(cornerRadius:5))
                            }.buttonStyle(.plain)
                        }
                    }
                }
                HStack(spacing:0) {
                    Button {open(ref)} label:{panel(ref,compact:true)}
                    Rectangle().fill(InkColor.seal.display(paper)).frame(width:50,height:1.5)
                        .overlay { InkGlyph("link",size:21).padding(6).background(paper.color,in:Circle()) }
                    Button {open(match.quote)} label:{panel(match.quote,compact:true)}
                }.buttonStyle(.plain)
                Text(match.caption).font(.subheadline.bold()).multilineTextAlignment(.center)
                HStack {
                    Button("Центр на второй книге"){select(match.quote)}
                    if InferenceMode.enabled {
                        Button("Сопоставить с ИИ"){
                            material=ReadingMaterial(title:"Две цитаты",text:"1. «\(ref.text)»\n\n2. «\(match.quote.text)»",comparison:true)
                        }
                    }
                }.buttonStyle(.bordered).font(.subheadline)
                DisclosureGroup("Показать обе цитаты полностью") {quotation(ref);quotation(match.quote)}
            } else { panel(ref,compact:false) }
        }.padding(16).background(paper.print.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
    }

    private func quotation(_ quote: QuoteRef) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text("«\(quote.text)»").font(.system(.title3,design:.serif)).lineSpacing(5)
                .multilineTextAlignment(.leading).lineLimit(chosen == nil ? 4 : nil)
            Text([quote.book.title,quote.book.author].filter { !$0.isEmpty }.joined(separator:" · "))
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func open(_ quote: QuoteRef) {
        let book = quote.book
        var position = Double(quote.section)
        if !book.isPDF, let text = try? String(contentsOf:book.section(quote.section),encoding:.utf8) {
            position += min(0.99999,Double(quote.offset) / Double(max(1,text.utf16.count)))
        }
        UserDefaults.standard.set(position,forKey:book.positionKey)
        library.opened(book)
        reading = book
    }
}
