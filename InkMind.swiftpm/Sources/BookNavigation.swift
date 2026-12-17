import SwiftUI
import PDFKit
import NaturalLanguage

enum NavTab: String, CaseIterable, Identifiable {
    case contents = "Главы", entities = "X-Ray", marks = "Закладки", figures = "Рисунки"
    var id: String { rawValue }
}

private typealias Place = Chapter

extension Chapter {
    static func outline(_ doc: PDFDocument) -> [Chapter] {
        var result = [Chapter]()
        var seen = Set<Int>()
        func add(_ root: PDFOutline, depth: Int) {
            guard depth < 16 else { return }
            for n in 0..<root.numberOfChildren {
                guard result.count < 6000, let node = root.child(at:n) else { return }
                if let page = node.destination?.page, let title = node.label {
                    let i = doc.index(for:page)
                    if i >= 0 && i < doc.pageCount && seen.insert(i).inserted {
                        result.append(Chapter(title:title,index:i))
                    }
                }
                add(node,depth:depth+1)
            }
        }
        if let root = doc.outlineRoot { add(root,depth:0) }
        return result.sorted { $0.index < $1.index }
    }
}

private struct ReadingIndex {
    var sections = [String]()
    var contents = [Place]()
    var media = BookMedia()
    var limited = false

    static func load(_ book: Book) -> ReadingIndex {
        var result = ReadingIndex()
        if book.isPDF {
            guard let doc = PDFDocument(url: book.pdf) else { return result }
            result.contents = Chapter.outline(doc)
            var budget = 10_000_000
            if doc.allowsCopying {
                for n in 0..<book.count {
                    guard budget > 0, !Task.isCancelled else { result.limited = true; break }
                    let text = autoreleasepool { doc.page(at: n)?.string ?? "" }
                    budget -= text.utf8.count
                    result.sections.append(text)
                }
            }
        } else {
            if let bytes = try? Data(contentsOf: book.media),
               let media = try? JSONDecoder().decode(BookMedia.self, from: bytes) { result.media = media }
            let headings = Set(result.media.headings)
            for i in 0..<book.count {
                if Task.isCancelled { break }
                let s = (try? String(contentsOf: book.section(i), encoding: .utf8)) ?? ""
                result.sections.append(s)
                result.contents += Chapter.scan(s,section:i,headings:headings)
            }
        }
        result.contents = Chapter.finish(result.contents,count:book.count,pdf:book.isPDF)
        return result
    }

    func find(_ term: String, until: Int, limit: Int, exact: Bool = false) -> [Place] {
        guard !term.isEmpty else { return [] }
        var result = [Place]()
        for (index, string) in sections.enumerated() where index <= until {
            let text = string as NSString
            let end = index == until ? min(text.length, limit) : text.length
            var start = 0
            while start < end && result.count < 1000 {
                let found = text.range(of: term, options: exact ? [] : .caseInsensitive,
                                       range: NSRange(location: start, length: end - start))
                guard found.location != NSNotFound, found.length > 0 else { break }
                start = NSMaxRange(found)
                if exact {
                    func letter(_ i: Int) -> Bool {
                        guard i >= 0, i < text.length, let u = Unicode.Scalar(text.character(at: i)) else { return false }
                        return CharacterSet.letters.contains(u)
                    }
                    if letter(found.location - 1) || letter(start) { continue }
                }
                let lo = max(0, found.location - 42), hi = min(end, start + 75)
                let range = text.rangeOfComposedCharacterSequences(for: NSRange(location: lo, length: hi - lo))
                let sentence = text.substring(with: range).replacingOccurrences(of: "\n", with: " ")
                result.append(Place(title: (lo > 0 ? "…" : "") + sentence + (hi < end ? "…" : ""),
                                    index: index, offset: found.location))
            }
        }
        return result
    }

    struct Name: Identifiable {
        let id: String
        var type: String
        var count = 0
    }

    func names(until: Int, limit: Int) -> [Name] {
        var names = [String: Name]()
        let ignored: Set<String> = ["Это","Когда","Что","Был","Была","Тогда","Теперь","Но","Для","Она","Они",
            "Он","Если","Так","Глава","Ещё","Или","Как","Часть","Только","Таблица","Иллюстрация","The","And"]
        let tagger = NLTagger(tagSchemes: [.nameType])
        for (n, section) in sections.enumerated() where n <= until {
            if Task.isCancelled { return [] }
            let ns = section as NSString
            let s = n == until ? ns.substring(to: min(limit, ns.length)) : section
            tagger.string = s
            let source = s as NSString
            source.enumerateSubstrings(in: NSRange(location: 0, length: source.length),
                                        options: [.byWords, .substringNotRequired]) { _, span, _, stop in
                if Task.isCancelled { stop.pointee = true; return }
                let word = source.substring(with: span)
                guard word.count >= 3, word.count < 45, word.first?.isUppercase == true,
                      !ignored.contains(word), let start = Range(span, in: s)?.lowerBound else { return }
                let prior = source.substring(with: NSRange(location: max(0, span.location - 22),
                                                          length: min(22, span.location))).lowercased()
                let tag = tagger.tag(at: start, unit: .word, scheme: .nameType).0
                let location = tag == .placeName || ["город ", "городе ", "озеро ", "река ", "деревне ", "из ", " в ", "море ", "улица "]
                    .contains(where: { prior.hasSuffix($0) })
                let type = location ? "Места" : (tag == .personalName ? "Персонажи" : "Имена")
                var item = names[word] ?? Name(id: word, type: type)
                if type != "Имена" { item.type = type }
                item.count += 1
                if names.count < 25000 || names[word] != nil { names[word] = item }
            }
        }
        return Array(names.values.filter { $0.count > 1 || $0.type != "Имена" }.sorted {
            $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count
        }.prefix(500))
    }
}

struct BookNavigation: View {
    let book: Book
    let index: Int
    let visible: NSRange
    @ObservedObject var marks: Marks
    @State var tab: NavTab
    let figure: String
    let jump: (Int, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @State private var guide = ReadingIndex()
    @State private var loaded = false
    @State private var query = ""
    @State private var results = [Place]()
    @State private var page = ""
    @State private var names = [ReadingIndex.Name]()
    @State private var scanning = false
    @State private var whole = false
    @State private var selected = ""
    @State private var editing: Annotation?
    @State private var newest = false
    @State private var asset: Figure?
    @State private var expanded = false
    @State private var analysis: ReadingMaterial?

    private var currentChapter: Int? {
        guide.contents.lastIndex { $0.containsStart(index,book.isPDF ? 0 : visible.location) }
    }
    private func analyze(_ n: Int) {
        guard guide.contents.indices.contains(n) else { return }
        let start = guide.contents[n]
        let end = guide.contents.indices.contains(n+1) ? guide.contents[n+1] : nil
        let (text,cut) = ReadingMaterial.chapter(start,next:end,sections:guide.sections)
        let excerpts = marks.items.filter { mark in
            mark.isQuotation && start.containsStart(mark.section,mark.range.location)
                && end?.containsStart(mark.section,mark.range.location) != true
        }.sorted { ($0.section,$0.range.location) < ($1.section,$1.range.location) }
        let quotes = excerpts.prefix(100).map { $0.quote }.joined(separator:"\n\n")
        analysis = ReadingMaterial(title:start.title,text:text,quotes:quotes,excerpt:cut || (guide.limited && (end?.index ?? book.count) > guide.sections.count))
    }

    private var last: Int { whole ? book.count : index }
    private var limit: Int { book.isPDF ? Int.max : NSMaxRange(visible) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("Раздел", selection: $tab) {
                    ForEach(NavTab.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal)
                if tab == .contents || tab == .entities {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("Поиск по тексту", text: $query).autocorrectionDisabled()
                        if !query.isEmpty { Button("Очистить") { query = "" } }
                    }.padding(.horizontal, 22)
                }
                if !loaded && tab != .marks { Spacer(); ProgressView(); Spacer() }
                else {
                    List {
                        switch tab {
                        case .contents: contents
                        case .entities: entities
                        case .marks: ribbons
                        case .figures: figures
                        }
                    }.listStyle(.plain).scrollContentBackground(.hidden)
                }
            }.background(PaperStock(paper: paper).ignoresSafeArea())
                .navigationTitle("По книге").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Готово") { dismiss() } }
        }
        .printed(on: paper, shade: shade)
        .sheet(item:$analysis) { item in BookAnalysis(source:item) }
        .sheet(item: $editing) { mark in MarkEditor(mark: mark) { marks.save($0) } }
        .sheet(item: $asset) { item in EnlargedFigure(item: item, book: book) }
        .task {
            let work = Task.detached(priority: .userInitiated) { ReadingIndex.load(book) }
            guide = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            loaded = true
            if !figure.isEmpty { asset = available.first { $0.id == figure } }
        }
        .task(id: "\(loaded)-\(whole)-\(tab.rawValue)") {
            guard loaded, tab == .entities else { return }
            scanning = true
            let data = guide, end = last, stop = limit
            let work = Task.detached { data.names(until: end, limit: stop) }
            let list = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            if !Task.isCancelled { names = list; scanning = false }
        }
        .task(id: "\(loaded)-\(whole)-\(tab.rawValue)-\(query)-\(selected)") {
            guard loaded else { return }
            results = []
            let exact = query.isEmpty && tab == .entities
            let term = exact ? selected : query
            guard !term.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(210))
            guard !Task.isCancelled else { return }
            let data = guide, end = tab == .entities ? last : book.count, stop = limit
            let found = await Task.detached { data.find(term, until: end, limit: stop, exact: exact) }.value
            if !Task.isCancelled { results = found }
        }
    }

    private func open(_ place: Place) {
        let length = guide.sections.indices.contains(place.index) ? guide.sections[place.index].utf16.count : 0
        jump(place.index, book.isPDF ? 0 : Double(place.offset) / Double(max(1, length)))
        dismiss()
    }

    @ViewBuilder private func links(_ items: [Place]) -> some View {
        if items.isEmpty { Text("Совпадений нет").foregroundStyle(.secondary) }
        ForEach(items) { place in
            Button { open(place) } label: {
                HStack {
                    Text(place.title).font(.system(.body, design: .serif)).multilineTextAlignment(.leading)
                    Spacer()
                    Text("\(place.index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }.padding(.vertical, 6)
            }.listRowBackground(place.index == index ? paper.print.opacity(0.06) : Color.clear)
        }
        if items.count == 1000 { Text("Показаны первые 1 000 совпадений.") }
    }

    @ViewBuilder private var contents: some View {
        HStack {
            Text(book.isPDF ? "Страница" : "Часть")
            TextField("\(index + 1)", text: $page).keyboardType(.numberPad).frame(width: 72)
            Text("из \(book.count)").foregroundStyle(.secondary)
            Spacer()
            Button("Перейти") {
                if let p = Int(page), (1...book.count).contains(p) { jump(p - 1, 0); dismiss() }
            }.disabled(!(1...book.count).contains(Int(page) ?? -1))
        }
        if guide.limited { Text("Поиск ограничен первыми 10 МБ текста PDF.") }
        if query.isEmpty {
            if let current = currentChapter {
                if InferenceMode.enabled {
                Button { analyze(current) } label: { Label("Разбор текущей главы и цитат",systemImage:"text.magnifyingglass") }
                Text("Кнопка справа от заголовка открывает выжимку или анализ. В разбор может попасть текст до конца выбранной главы.")
                    .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(Array(guide.contents.enumerated()), id: \.element.id) { n, place in
                HStack {
                    Button { open(place) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 15) {
                        Text(String(format: "%02d", n + 1)).font(.system(.title3, design:.serif, weight:.bold))
                            .monospacedDigit().foregroundStyle(.secondary).frame(minWidth:36,alignment:.leading)
                        Text(place.title).font(.system(.headline,design:.serif,weight:.bold))
                            .multilineTextAlignment(.leading)
                        Spacer()
                        if n == currentChapter { Image(systemName:"bookmark.fill").font(.caption) }
                        else { Text("\(book.isPDF ? "стр." : "ч.") \(place.index + 1)").font(.caption).foregroundStyle(.secondary) }
                    }.padding(.vertical,9)
                    }.buttonStyle(.borderless)
                    if InferenceMode.enabled {
                    Button { analyze(n) } label: {
                        Image(systemName:"text.magnifyingglass").frame(width:44,height:44)
                    }.buttonStyle(.borderless).accessibilityLabel("Разобрать с ИИ")
                    }
                }.listRowBackground(n == currentChapter ? paper.print.opacity(0.06) : Color.clear)
            }
        } else { links(results) }
    }

    @ViewBuilder private var entities: some View {
        Toggle("Включая непрочитанные страницы", isOn: $whole)
        if !query.isEmpty { links(results) }
        else if !selected.isEmpty {
            Button("‹ Все имена и места") { selected = "" }
            Section(selected) { links(results) }
        } else if scanning { ProgressView() }
        else {
            Text("Имена и места распознаны на iPad. Возможны ошибки. Разные формы слова считаются отдельно.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(["Персонажи", "Места", "Имена"], id: \.self) { kind in
                let items = names.filter { $0.type == kind }
                if !items.isEmpty {
                    Section(kind) {
                        ForEach(items) { item in
                            Button { selected = item.id } label: {
                                HStack { Text(item.id); Spacer(); Text("\(item.count)").monospacedDigit() }
                            }
                        }
                    }
                }
            }
            if names.isEmpty { Text("Пока нет имён. Попробуйте поиск по тексту.") }
        }
    }

    @ViewBuilder private var ribbons: some View {
        Picker("Порядок", selection: $newest) {
            Text("По книге").tag(false)
            Text("Сначала новые").tag(true)
        }.pickerStyle(.segmented)
        ForEach(0..<3, id: \.self) { kind in
            let bookmark = kind == 0
            let group = marks.items.filter { mark in
                if bookmark { return mark.bookmark == true }
                if kind == 1 { return mark.tool == .favorite }
                return mark.bookmark != true && mark.tool != .favorite
            }
            let ordered = newest ? Array(group.reversed()) : group.sorted {
                ($0.section, $0.range.location) < ($1.section, $1.range.location)
            }
            Section(bookmark ? "Закладки" : (kind == 1 ? "Избранное" : "Пометки и заметки")) {
                if group.isEmpty { Text(bookmark ? "Коснитесь ленты вверху страницы." : (kind == 1 ? "Нарисуйте сердечко на абзаце." : "Включите карандаш над текстом.")) }
                ForEach(ordered) { item in
                    HStack {
                        Button {
                            open(Place(title: "", index: item.section, offset: item.range.location))
                        } label: {
                            HStack(alignment: .top) {
                                Image(systemName: bookmark ? "bookmark.fill" : item.tool.symbol)
                                    .foregroundStyle(Color(uiColor: item.pigment.color(paper == .night)))
                                VStack(alignment: .leading, spacing: 5) {
                                    if bookmark {
                                        Text(item.bookmarkName).bold().lineLimit(2)
                                        if let kind=item.bookmarkKind { Text(kind).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    if !item.comment.isEmpty && (!bookmark || item.bookmarkTitle != nil) { Text(item.comment).bold().lineLimit(2) }
                                    Text(item.quote).font(.system(.body, design: .serif)).lineLimit(3)
                                    Text("\(book.isPDF ? "Страница" : "Часть") \(item.section + 1)").font(.caption)
                                }.multilineTextAlignment(.leading)
                            }
                        }.disabled(!loaded).buttonStyle(.borderless)
                        Spacer()
                        Menu {
                            if item.isQuotation && InferenceMode.enabled {
                                Button("Выжимка по цитате") { analysis = ReadingMaterial(title:"Цитата",text:item.quote) }
                            }
                            Button("Изменить") { editing = item }
                            Button("Удалить", role: .destructive) { marks.save(item, delete: true) }
                        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                    }
                }
            }
        }
    }

    private var available: [Figure] {
        guide.media.pictures.map { Figure(id: "Иллюстрация \($0)", number: $0) } +
            guide.media.tables.enumerated().map { Figure(id: "Таблица \($0.offset + 1)", number: 0, rows: $0.element) }
    }

    @ViewBuilder private var figures: some View {
        if book.isPDF { Text("Вернитесь к странице и разведите два пальца на рисунке или таблице.") }
        else if available.isEmpty { Text("В этой копии нет сохранённых изображений или таблиц. Для старых книг повторно добавьте исходный файл.") }
        else {
            ForEach(available) { item in
                Button { asset = item } label: {
                    Label(item.id, systemImage: item.number == 0 ? "tablecells" : "photo")
                }
            }
        }
    }
}

private struct Figure: Identifiable {
    let id: String
    let number: Int
    var rows = [[String]]()
}

private struct EnlargedFigure: View {
    let item: Figure
    let book: Book
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        let factor = max(0.5, min(5, scale * pinch))
        VStack {
            HStack {
                Text(item.id).font(.system(.headline, design: .serif))
                Spacer()
                Button { scale = max(0.5, scale - 0.25) } label: { Image(systemName: "minus") }
                Button("\(Int(factor * 100)) %") { scale = 1 }.monospacedDigit()
                Button { scale = min(5, scale + 0.25) } label: { Image(systemName: "plus") }
                Spacer()
                Button("Готово") { dismiss() }
            }.padding()
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    if item.number > 0, let image = UIImage(contentsOfFile: book.illustration(item.number).path) {
                        Image(uiImage: image).resizable().scaledToFit().frame(width: geo.size.width * factor)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(item.rows.indices, id: \.self) { r in
                                HStack(alignment: .top, spacing: 0) {
                                    ForEach(item.rows[r].indices, id: \.self) { c in
                                        Text(item.rows[r][c]).font(.system(size: 17 * factor, design: .serif))
                                            .padding(8 * factor).frame(width: 175 * factor, alignment: .leading)
                                    }
                                }.background(paper.print.opacity(r % 2 == 0 ? 0.07 : 0))
                            }
                        }
                    }
                }.simultaneousGesture(MagnifyGesture().updating($pinch) { event, state, _ in
                    state = event.magnification
                }.onEnded { event in scale = min(5, max(0.5, scale * event.magnification)) })
            }
        }.printed(on: paper)
    }
}
