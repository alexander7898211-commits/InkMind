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
                        quotation(chosen)
                        HStack(spacing:16) {
                            Button("Открыть в книге") { open(chosen) }
                            Button("Разобрать цитату") { material = ReadingMaterial(title:"Цитата",text:chosen.text) }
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
                                    Button("Сопоставить") {
                                        material = ReadingMaterial(title:"Две цитаты",
                                            text:"1. «\(chosen.text)»\n\n2. «\(pair.quote.text)»",comparison:true)
                                    }
                                }.buttonStyle(.bordered)
                                Hairline()
                            }
                        }
                    } else {
                        Text("Выберите цитату. InkMind подберёт в других книгах заметки с общими словами и темами. Поиск работает на iPad. ИИ получает только выбранные цитаты после подтверждения.")
                            .foregroundStyle(.secondary).font(.subheadline)
                        TextField("Поиск по тексту или названию книги",text:$search).textFieldStyle(.roundedBorder)
                        if quotes.isEmpty {
                            ContentUnavailableView("Здесь встретятся ваши книги",systemImage:"books.vertical",
                                description:Text("Нарисуйте сердечко, выделите текст маркером или подчеркните фразу в двух книгах."))
                        } else {
                            LazyVStack(alignment:.leading,spacing:15) {
                                ForEach(filtered) { quote in
                                    Button { select(quote) } label: {
                                        HStack {
                                            quotation(quote)
                                            Spacer()
                                            Image(systemName:"chevron.right").foregroundStyle(.secondary)
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    Hairline()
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
        chosen = quote
        showAll = false
        let other = quotes.filter { $0.book.id != quote.book.id }
        pairs = other.map { Parallel(quote:$0,shared:TopicMatch.shared($0.keys,quote.keys)) }
            .sorted { $0.score > $1.score }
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
