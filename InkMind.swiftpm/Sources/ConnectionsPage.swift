import SwiftUI

private struct PassageCard: Identifiable {
    let book: Book
    let uuid: UUID
    let kind: IdeaKind
    let label: String
    let section: Int?
    let offset: Int
    let text: String
    let comment: String
    let keys: Set<String>
    var id: String { book.id.uuidString + "/" + uuid.uuidString + "/" + kind.rawValue }
    var body: String { [text,comment].filter{!$0.isEmpty}.joined(separator:"\n") }

    static func load(_ books: [Book], pads:[PadFile]) -> [PassageCard] {
        var list=[PassageCard]()
        let bySource=Dictionary(grouping:pads.filter{$0.source != nil},by:\.source)
        for book in books {
            if Task.isCancelled {break}
            autoreleasepool {
                func add(_ id:UUID, _ kind:IdeaKind, _ label:String, _ section:Int?, _ offset:Int,
                         _ text:String, _ note:String) {
                    let content=text.trimmingCharacters(in:.whitespacesAndNewlines)
                    let comment=note.trimmingCharacters(in:.whitespacesAndNewlines)
                    guard !content.isEmpty || !comment.isEmpty else {return}
                    let words=String(content.prefix(1600)) + " " + String(comment.prefix(1600))
                    list.append(PassageCard(book:book,uuid:id,kind:kind,label:label,section:section,
                        offset:max(0,offset),text:content,comment:comment,keys:TopicMatch.keys(words)))
                }
                let url=book.folder.appendingPathComponent("margins.json")
                let marks=(try? StudioDisk.load([Annotation].self,from:url)) ?? []
                for item in marks.reversed() {
                    let title=item.bookmarkTitle?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
                    let details=[title,item.comment].filter{!$0.isEmpty}.joined(separator:" · ")
                    if item.bookmark == true {
                        add(item.id,.bookmark,"Закладка",item.section,item.range.location,item.quote,details)
                    } else if item.tool == .note || !details.isEmpty {
                        add(item.id,.note,"Заметка",item.section,item.range.location,item.quote,details)
                    } else if item.isQuotation {
                        let label=item.tool == .underline ? "Подчёркнуто" : item.tool.rawValue
                        add(item.id,.excerpt,label,item.section,item.range.location,item.quote,"")
                    }
                }
                for pad in bySource[book.id] ?? [] {
                    for (n,page) in pad.pages.enumerated() {
                        let content=page.searchableText
                        add(page.id,.page,"Лист \(n+1)",pad.section,pad.anchor ?? 0,"",content)
                    }
                }
                let history=(try? StudioDisk.load([Note].self,from:book.notesURL)) ?? []
                for note in history where note.saved {
                    add(note.id,.reply,"Сохранённый ответ",nil,0,note.text,note.answer)
                }
            }
        }
        var seen=Set<String>()
        return list.filter{seen.insert($0.id).inserted}
    }
}

private struct ConnectionSet {
    var rows=[PassageCard]()
    var pairs=[IdeaPair]()
    var topics=[String]()
    init() {}
    init(_ all:[PassageCard], _ scope:IdeaScope) {
        rows=all.filter{scope.includes($0.book.id,$0.kind)}
        pairs=IdeaPair.suggestions(rows.map{($0.book.id,$0.keys)},scope:scope)
        var histogram=[String:Int]()
        for pair in pairs { for k in pair.shared { histogram[k,default:0]+=1 } }
        topics=histogram.keys.sorted{ a,b in
            if a.hasPrefix("• ") != b.hasPrefix("• ") {return a.hasPrefix("• ")}
            let x=histogram[a] ?? 0, y=histogram[b] ?? 0
            return x==y ? a<b : x>y
        }
    }
}

private struct ConnectionSetup: View {
    let books:[Book]
    let entries:[PassageCard]
    @State var scope:IdeaScope
    @State var multiple:Bool
    let apply:(IdeaScope)->Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper=Paper.paper
    @State private var query = ""
    private var counts:[UUID:Int] {
        var result=[UUID:Int]()
        for card in entries where scope.kinds.contains(card.kind) { result[card.book.id,default:0]+=1 }
        return result
    }
    private func pick(_ id:UUID) {
        if !multiple { scope.books=[id] }
        else if scope.books.contains(id) {scope.books.remove(id)}
        else {scope.books.insert(id)}
    }
    var body: some View {
        let available=counts
        let amount=scope.books.reduce(0){$0+(available[$1] ?? 0)}
        let enoughBooks=scope.books.count >= (multiple ? 2:1)
        let enoughSources = !multiple || !scope.crossOnly || scope.books.filter{available[$0] != nil}.count >= 2
        NavigationStack {
            Form {
                Section {
                    Picker("Книги",selection:$multiple) {
                        Text("Одна книга").tag(false)
                        Text("Несколько книг").tag(true)
                    }.pickerStyle(.segmented)
                    .onChange(of:multiple) { _, many in
                        scope.crossOnly=many
                        if !many {
                            let keep=books.first{scope.books.contains($0.id) && available[$0.id] != nil}
                            scope.books=Set([keep?.id].compactMap{$0})
                        }
                    }
                    if multiple { Toggle("Только между разными книгами",isOn:$scope.crossOnly) }
                }
                Section("Что сопоставить") {
                    ForEach(IdeaKind.allCases,id:\.self) { kind in
                        Toggle(kind.rawValue,isOn:Binding(get:{scope.kinds.contains(kind)},set:{ value in
                            if value {scope.kinds.insert(kind)} else {scope.kinds.remove(kind)}
                        }))
                    }
                }
                Section {
                    TextField("Найти книгу или автора",text:$query)
                    if multiple {
                        HStack {
                            Button("Выбрать все с записями") {scope.books=Set(available.keys)}
                            Spacer()
                            Button("Снять выбор") {scope.books.removeAll()}
                        }.buttonStyle(.borderless)
                    }
                    ForEach(books.filter{query.isEmpty || ($0.title+" "+$0.author).localizedCaseInsensitiveContains(query)}) { book in
                        Button {pick(book.id)} label: {
                            HStack(spacing:14) {
                                Image(systemName:scope.books.contains(book.id) ? "checkmark.circle.fill":"circle")
                                VStack(alignment:.leading) {
                                    Text(book.title).font(.headline).lineLimit(2)
                                    Text(book.author).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(available[book.id] ?? 0)").monospacedDigit()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                } header: { Text("Книг выбрано · \(scope.books.count)") }
            }
            .safeAreaInset(edge:.bottom) {
                HStack {
                    if !enoughBooks {Text(multiple ? "Выберите хотя бы две книги":"Выберите книгу")}
                    else if !enoughSources {Text("Нужны записи хотя бы в двух книгах")}
                    else if amount < 2 {Text("Для сравнения нужны две записи")}
                    else { Text("Записей для сравнения · \(amount)") }
                    Spacer()
                    Button("Построить связи") { apply(scope);dismiss() }
                        .buttonStyle(.borderedProminent).tint(paper.print).foregroundStyle(paper.color)
                        .disabled(!enoughBooks || amount < 2 || !enoughSources)
                }.font(.subheadline).padding().background(paper.color)
            }
            .navigationTitle("Построить связи").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) {Button("Отмена"){dismiss()}} }
        }.printed(on:paper)
    }
}

struct ConnectionsPage: View {
    @ObservedObject var library:Library
    @AppStorage("paper") private var paper=Paper.paper
    @State private var entries=[PassageCard]()
    @State private var result=ConnectionSet()
    @State private var scope=IdeaScope()
    @State private var setting=false
    @State private var loaded=false
    @State private var topic:String?
    @State private var search=""
    @State private var base:Int?
    @State private var second:Int?
    @State private var all=false
    @State private var revision=UUID()
    @State private var reading:Book?
    @State private var analysis:ReadingMaterial?
    @State private var note=""
    @State private var category=3
    @State private var notice=""
    @State private var saved=false
    private var rows:[PassageCard] {result.rows}
    private var books:[Book] {
        let ids=Set(rows.map{$0.book.id})
        return library.books.filter{ids.contains($0.id)}
    }
    private var accent:Color {InkColor.seal.display(paper)}
    private var initialScope:IdeaScope {
        var config=scope
        if config.books.isEmpty {
            config.books=Set(entries.filter{config.kinds.contains($0.kind)}.map{$0.book.id})
            if config.books.isEmpty,let first=library.books.first {config.books=[first.id]}
        }
        return config
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    if !loaded { ProgressView("Собираю записи…") }
                    else if let base, rows.indices.contains(base) { detail(base) }
                    else { board }
                }.frame(maxWidth:980,alignment:.leading).padding(24)
            }.id(base).background(PaperStock(paper:paper).ignoresSafeArea())
                .navigationTitle("Связи").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.primaryAction) {
                        Button {setting=true} label:{
                            Label("Построить связи",systemImage:"point.3.connected.trianglepath.dotted")
                                .labelStyle(.titleAndIcon)
                        }.disabled(!loaded || library.books.isEmpty)
                    }
                }
        }.printed(on:paper)
            .sheet(isPresented:$setting) {
                ConnectionSetup(books:library.books,entries:entries,scope:initialScope,multiple:initialScope.books.count>1) {
                    scope=$0
                    refresh()
                }
            }
            .sheet(item:$analysis) { source in
                BookAnalysis(source:source,keep:source.comparison ? { value in note=value;analysis=nil } : nil)
            }
            .fullScreenCover(item:$reading,onDismiss:refresh) { Reader(book:$0) }
            .task(id:revision) {
                let current=library.books, pads=PadStore.shared.pads, options=scope
                let work=Task.detached(priority:.userInitiated) { () -> ([PassageCard],ConnectionSet) in
                    let list=PassageCard.load(current,pads:pads)
                    var chosen=options
                    if options.books.isEmpty {
                        chosen.crossOnly=Set(list.filter{chosen.kinds.contains($0.kind)}.map{$0.book.id}).count>1
                    }
                    return (list,ConnectionSet(list,chosen))
                }
                let data=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
                guard !Task.isCancelled else{return}
                entries=data.0;result=data.1
                if scope.books.isEmpty {scope.crossOnly=books.count>1}
                loaded=true
            }
    }
    private func refresh() {
        base=nil;second=nil;topic=nil;search="";loaded=false;revision=UUID()
    }
    private func choose(_ index:Int, _ partner:Int?=nil) {
        base=index;second=partner;all=false;note="";notice="";saved=false;category=3
    }
    private func matches(_ ref:PassageCard)->Bool {
        (topic == nil || ref.keys.contains(topic ?? "")) &&
            (search.isEmpty || (ref.book.title+" "+ref.body).localizedCaseInsensitiveContains(search))
    }
    private var board:some View {
        let filtered=rows.indices.filter{matches(rows[$0])}
        let groups=Dictionary(grouping:filtered,by:{rows[$0].book.id})
        let suggestions=result.pairs.filter{pair in
            (topic == nil || pair.shared.contains(topic ?? "")) && (matches(rows[pair.a]) || matches(rows[pair.b]))
        }
        return VStack(alignment:.leading,spacing:18) {
            HStack(alignment:.center) {
                statistic("Книг",books.count)
                statistic("Записей",rows.count)
                statistic("Параллелей",result.pairs.count)
                if !scope.books.isEmpty {
                    Button("Все книги"){scope=IdeaScope();refresh()}.buttonStyle(.bordered)
                }
            }.padding(17).overlay(Rectangle().stroke(paper.print.opacity(0.24)))
            if rows.isEmpty {
                ContentUnavailableView("Здесь встретятся ваши записи",systemImage:"link",
                    description:Text("Выделите фразу, поставьте закладку или напишите заметку в книге. Для сравнения достаточно двух записей."))
            } else {
                TextField("Поиск по тексту, заметкам и книгам",text:$search).textFieldStyle(.roundedBorder)
                if !result.topics.isEmpty {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack {
                            Button("Все темы"){topic=nil}.buttonStyle(.bordered)
                            ForEach(Array(result.topics.prefix(16)),id:\.self) { name in
                                Button { topic=topic==name ? nil:name } label:{
                                    Text(IdeaPair.label(name)).font(.subheadline)
                                        .padding(.horizontal,13).frame(height:36)
                                        .foregroundStyle(topic==name ? paper.color:paper.print)
                                        .background(topic==name ? paper.print:paper.print.opacity(0.07),in:Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                if !suggestions.isEmpty {
                    Text("Возможные параллели").font(.system(.title2,design:.serif))
                    ScrollView(.horizontal,showsIndicators:false) {
                        LazyHStack(alignment:.top,spacing:15) {
                            ForEach(suggestions) { pair in
                                Button {choose(pair.a,pair.b)} label: {
                                    VStack(alignment:.leading,spacing:12) {
                                        Label(pair.caption,systemImage:"link").font(.subheadline.bold()).lineLimit(1).foregroundStyle(accent)
                                        mini(rows[pair.a])
                                        Hairline()
                                        mini(rows[pair.b])
                                    }.multilineTextAlignment(.leading).padding(17).frame(width:325,alignment:.leading)
                                        .background(paper.print.opacity(0.042),in:RoundedRectangle(cornerRadius:9))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                Text("Выберите запись для сравнения. Совпадения по словам и темам подбираются на iPad.")
                    .foregroundStyle(.secondary).font(.subheadline)
                if filtered.isEmpty {ContentUnavailableView.search(text:search)}
                ForEach(books) { book in
                    if let items=groups[book.id] {
                        HStack(spacing:13) {
                            Cover(book:book).frame(width:36,height:51)
                            VStack(alignment:.leading) {
                                Text(book.title).font(.system(.title3,design:.serif,weight:.semibold))
                                Text(book.author).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(String(items.count)).monospacedDigit()
                        }
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:218,maximum:445),spacing:16,alignment:.top)],spacing:14) {
                            ForEach(items,id:\.self) { n in
                                Button {choose(n)} label:{panel(rows[n],compact:true)}.buttonStyle(.plain)
                            }
                        }
                        Hairline()
                    }
                }
            }
        }
    }

    private func statistic(_ title:String,_ n:Int)->some View {
        VStack(alignment:.leading) {
            Text(String(n)).font(.system(.largeTitle,design:.serif))
            Text(title).font(.caption)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func mini(_ ref:PassageCard)->some View {
        VStack(alignment:.leading,spacing:4) {
            Text(ref.book.title+" · "+ref.label).font(.caption).lineLimit(1).foregroundStyle(.secondary)
            Text(ref.body).font(.system(.body,design:.serif)).lineLimit(2,reservesSpace:true)
        }
    }
    private func panel(_ ref:PassageCard,compact:Bool)->some View {
        VStack(alignment:.leading,spacing:11) {
            Text(ref.label).font(.caption.bold()).foregroundStyle(accent)
            if !compact { Text(ref.book.title).font(.headline) }
            if !ref.text.isEmpty {
                Text("«\(ref.text)»").font(.system(.body,design:.serif)).lineSpacing(3).lineLimit(compact ? 4:nil)
            }
            if !ref.comment.isEmpty {
                if !ref.text.isEmpty {Hairline()}
                Text(ref.comment).font(.subheadline).lineLimit(compact ? 4:nil)
            }
            if !compact {
                Button(ref.section == nil ? "Продолжить книгу":"К месту в книге"){open(ref)}
                    .font(.subheadline).buttonStyle(.bordered)
            }
        }.frame(maxWidth:.infinity,minHeight:compact ? 106:140,alignment:.topLeading)
            .multilineTextAlignment(.leading).padding(16).background(paper.color)
            .overlay(Rectangle().stroke(paper.print.opacity(0.23)))
    }

    private func candidates(_ i:Int)->[IdeaPair] {
        let start=rows[i]
        let options=rows.indices.compactMap{j -> IdeaPair? in
            guard i != j,scope.canPair(start.book.id,rows[j].book.id) else{return nil}
            return IdeaPair(a:i,b:j,shared:TopicMatch.shared(start.keys,rows[j].keys))
        }
        return options.sorted{a,b in a.score == b.score ? a.b<b.b:a.score>b.score}
    }
    private func detail(_ i:Int)->some View {
        let start=rows[i]
        let matches=candidates(i)
        let visible=matches.filter{all || !$0.shared.isEmpty || $0.b==second}
        let current=visible.first(where:{$0.b==second}) ?? visible.first
        return VStack(alignment:.leading,spacing:16) {
            Button {base=nil;second=nil} label: {Label("К записям",systemImage:"chevron.left")}
            if let current { comparison(current) }
            else {panel(start,compact:false)}
            if InferenceMode.enabled {
                Button("Разобрать запись с ИИ") {analysis=ReadingMaterial(title:start.label,text:start.body)}
            }
            Hairline()
            Text("С чем сравнить").font(.system(.title2,design:.serif))
            Toggle("Показать и без совпадений",isOn:$all)
            if matches.isEmpty { Text("Выберите другие книги или добавьте ещё одну запись.") }
            else if visible.isEmpty { Text("Общих слов пока нет. Включите все записи и выберите вторую вручную.") }
            LazyVStack(alignment:.leading,spacing:12) {
                ForEach(visible) { pair in
                    Button {choose(i,pair.b)} label: {
                        HStack(spacing:16) {
                            Image(systemName:current?.b==pair.b ? "checkmark.circle.fill":"circle")
                            mini(rows[pair.b])
                            Spacer()
                            Text(pair.caption).font(.caption).lineLimit(3).frame(maxWidth:145,alignment:.trailing)
                        }.padding(12).background(paper.print.opacity(current?.b==pair.b ? 0.1:0.035))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func comparison(_ pair:IdeaPair)->some View {
        let a=rows[pair.a], b=rows[pair.b]
        return VStack(alignment:.leading,spacing:14) {
            Label(pair.caption,systemImage:"link").font(.headline).foregroundStyle(accent)
            ViewThatFits(in:.horizontal) {
                HStack(spacing:0) {
                    panel(a,compact:false).frame(minWidth:232)
                    Rectangle().fill(accent).frame(width:44,height:1.5)
                        .overlay{InkGlyph("link",size:18).padding(5).background(paper.color,in:Circle())}
                    panel(b,compact:false).frame(minWidth:232)
                }
                VStack { panel(a,compact:false); panel(b,compact:false) }
            }
            HStack {
                Button("Поменять местами"){choose(pair.b,pair.a)}
                Spacer()
                if InferenceMode.enabled {
                    Button("Сопоставить с ИИ") {
                        analysis=ReadingMaterial(title:"Две записи",text:"1. \(a.book.title)\n\(a.body)\n\n2. \(b.book.title)\n\(b.body)",comparison:true)
                    }
                }
            }.font(.subheadline)
            Picker("Тип связи",selection:$category) {
                Text("Общая идея").tag(3)
                Text("Противоречие").tag(2)
                Text("Моя теория").tag(4)
            }.pickerStyle(.segmented)
            TextField("Что связывает эти записи?",text:$note,axis:.vertical).lineLimit(2...7).textFieldStyle(.roundedBorder)
            Button {pin(a,b,pair.caption)} label: {
                Label(saved ? "Сохранено в «Кабинете»":"Сохранить в «Кабинет»",systemImage:saved ? "checkmark":"pin")
            }.buttonStyle(.bordered).disabled(saved)
            if !notice.isEmpty {Text(notice).font(.footnote)}
        }
    }
    private func pin(_ a:PassageCard,_ b:PassageCard,_ caption:String) {
        let wall=WallStore.shared
        let label=note.trimmingCharacters(in:.whitespacesAndNewlines)
        func object(_ ref:PassageCard, _ x:Double,_ y:Double)->WallObject {
            WallObject(caption:ref.book.title+"\n"+ref.body,kind:"Цитата",bookID:ref.book.id,
                       section:ref.section,offset:ref.offset,x:x,y:y)
        }
        let ok=wall.update{ board in
            var y=0.28
            for n in 0..<22 {
                let proposed=0.28+Double(n)*0.39
                let pos=proposed<1 ? proposed : (n%2 == 0 ? proposed/2+0.65:-proposed/2+0.40)
                if !board.items.contains(where:{abs($0.y-pos)<0.23}) {y=pos;break}
            }
            let left=object(a,0.28,y), right=object(b,0.72,y)
            board.items += [left,right]
            board.threads.append(ThreadLink(from:left.id,to:right.id,category:category,note:label.isEmpty ? caption:label))
        }
        saved=ok
        notice=ok ? "Доска «\(wall.current.title)». Чтобы увидеть все пары, выберите «Показать все предметы»." :
            (wall.issue ?? "Не удалось записать связь.")
    }

    private func open(_ ref:PassageCard) {
        let book=ref.book
        if let n=ref.section,n>=0,n<book.count {
            var position=Double(n)
            if !book.isPDF,let text=try? String(contentsOf:book.section(n),encoding:.utf8) {
                position += min(0.99999,Double(ref.offset)/Double(max(1,text.utf16.count)))
            }
            UserDefaults.standard.set(position,forKey:book.positionKey)
        }
        library.opened(book)
        reading=book
    }
}
