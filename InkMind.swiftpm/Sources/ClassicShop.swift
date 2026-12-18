import SwiftUI

struct ClassicShop: View {
    @ObservedObject var store: ClassicStore
    @ObservedObject var flibusta: FlibustaStore
    @ObservedObject var library: Library
    let read: (Book) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @AppStorage("catalog.flibusta") private var remote = false
    @State private var path = [Classic]()
    @FocusState private var searching: Bool
    private var accent: Color {
        if InkMode.active { return .black }
        return paper == .night ? Color(red:0.93,green:0.68,blue:0.56) : Color(uiColor:InkColor.seal.dye)
    }
    private var hero: Classic? {
        let list = store.results.prefix(16)
        guard !list.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of:.day,in:.year,for:Date()) ?? 1
        return list[day % list.count]
    }

    var body: some View {
        NavigationStack(path:$path) {
            VStack(spacing:0) {
                header
                Hairline()
                if remote {
                    FlibustaShop(store:flibusta,library:library,paper:paper,accent:accent,read:read)
                } else if let index = store.index {
                    browser(index)
                } else if store.issue != nil {
                    ContentUnavailableView("Каталог недоступен",systemImage:"books.vertical")
                } else {
                    Spacer()
                    ProgressView("Расставляю книги")
                    Spacer()
                }
            }
            .toolbar(.hidden,for:.navigationBar)
            .navigationDestination(for:Classic.self) { item in
                detail(item)
                    .toolbar(.hidden,for:.navigationBar)
                    .background(PaperStock(paper:paper).ignoresSafeArea())
            }
            .background(PaperStock(paper:paper).ignoresSafeArea())
        }
        .safeAreaInset(edge:.bottom,spacing:0) {
            if !remote && (store.active != nil || store.lastAdded != nil) {
                VStack(spacing:0) {
                    Hairline()
                    ClassicTransfer(store:store,library:library,read:read)
                }
            }
        }
        .task(id:remote) { if !remote { await store.load() } }
        .onChange(of:store.filters) { old, new in store.runSearch(debounce:old.query != new.query) }
        .onChange(of:store.pace) { _,_ in store.runSearch() }
        .alert("Каталог",isPresented:Binding(get:{store.issue != nil},set:{if !$0 {store.issue=nil}})) {
            Button("Закрыть") { if store.index == nil { dismiss() } }
        } message: { Text(store.issue ?? "") }
        .printed(on:paper,shade:shade)
    }

    private var header: some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:16) {
                controls.fixedSize()
                Spacer()
                source.frame(width:330)
                Spacer()
                status.fixedSize()
            }
            VStack(spacing:4) {
                HStack { controls; Spacer(); status }
                source
            }
        }.buttonStyle(.plain).padding(.horizontal,24).padding(.vertical,6)
    }

    private var source: some View {
        Picker("Каталог",selection:$remote) {
            Text("Классика · GitHub").tag(false)
            Text("Флибуста").tag(true)
        }.pickerStyle(.segmented)
    }

    private var controls: some View {
        Button { dismiss() } label: {
            Label("Библиотека",systemImage:"chevron.left").font(.subheadline.bold()).frame(minHeight:44)
        }.accessibilityLabel("Вернуться в библиотеку")
    }

    @ViewBuilder private var status: some View {
        if remote {
            Label("Сайт",systemImage:"globe").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                .frame(minHeight:44)
        } else {
            Button {
                searching = false
                store.filters.saved.toggle()
            } label: {
                Label("Отложено · \(store.saved.count)",systemImage:store.filters.saved ? "bookmark.fill":"bookmark")
                    .font(.subheadline.weight(.medium)).frame(minHeight:44)
                    .foregroundStyle(store.filters.saved ? accent : paper.print)
            }
        }
    }

    private func browser(_ index: ClassicIndex) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    HStack(alignment:.lastTextBaseline) {
                        Text(store.filters.saved ? "Отложено · GitHub" : "Книжная лавка")
                            .font(.system(size:35,weight:.semibold,design:.serif))
                            .minimumScaleFactor(0.7).lineLimit(1)
                        Spacer()
                        Button {
                            if let pick = store.results.randomElement() { path = [pick] }
                        } label:{
                            Label("Наугад",systemImage:"dice").font(.subheadline.weight(.medium))
                                .frame(minHeight:44)
                        }.buttonStyle(.plain).disabled(store.results.isEmpty)
                    }.id("shop-top")
                    search
                    filters(index)
                    Label("Классика · EPUB с обложкой, без иллюстраций в тексте",systemImage:"text.alignleft")
                        .font(.footnote).foregroundStyle(.secondary)
                    if store.filters.browsing, let pick = hero {
                        showcase(pick)
                    }
                    sortBar
                    if store.results.isEmpty {
                        empty
                    } else {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:150,maximum:220),spacing:24,alignment:.top)],
                                  alignment:.leading,spacing:30) {
                            ForEach(store.results.prefix(visibleCount)) { item in
                                tile(item).onAppear {
                                    if visibleCount < store.results.count,
                                       item.id == store.results[visibleCount-1].id { visibleCount += 60 }
                                }
                            }
                        }
                    }
                    Hairline()
                    HStack {
                        Link("Источник · Russian Literature ↗",destination:ClassicIndex.source)
                        Spacer()
                        Button("Наверх") { proxy.scrollTo("shop-top",anchor:.top) }
                    }.font(.footnote)
                }
                .frame(maxWidth:1120,alignment:.leading).padding(.horizontal,26).padding(.vertical,20)
                .frame(maxWidth:.infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of:store.filters) { _,_ in visibleCount=60; proxy.scrollTo("shop-top",anchor:.top) }
        }
    }

    @State private var visibleCount = 60

    private var search: some View {
        HStack(spacing:12) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField("Автор, название или жанр",text:$store.filters.query)
                .focused($searching).autocorrectionDisabled().textInputAutocapitalization(.never)
                .submitLabel(.search).onSubmit {searching=false}
            if !store.filters.query.isEmpty {
                Button { store.filters.query="" } label:{Image(systemName:"xmark.circle.fill")}
                    .accessibilityLabel("Очистить поиск")
            }
        }.padding(.horizontal,16).frame(minHeight:50)
            .background(paper.print.opacity(0.064),in:RoundedRectangle(cornerRadius:10))
    }

    private func filters(_ index: ClassicIndex) -> some View {
        VStack(alignment:.leading,spacing:12) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach([""] + index.genres,id:\.self) { genre in
                        let selected = store.filters.genre == genre
                        Button {
                            store.filters.genre = selected ? "" : genre
                            searching = false
                        } label: {
                            Text(genre.isEmpty ? "Все жанры" : genre).font(.subheadline.weight(.medium))
                                .padding(.horizontal,14).frame(height:40)
                                .foregroundStyle(selected ? paper.color:paper.print)
                                .background(selected ? paper.print : paper.print.opacity(0.065),in:Capsule())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
                    }
                }
            }
            if let author = store.filters.author {
                Button { store.filters.author=nil } label:{
                    Label(author,systemImage:"xmark.circle").font(.subheadline.bold()).foregroundStyle(accent)
                }
            }
        }
    }

    private var sortBar: some View {
        HStack(spacing:12) {
            Text("Книги · \(store.results.count)").font(.system(.title3,design:.serif).bold())
                .lineLimit(1).minimumScaleFactor(0.75)
            Spacer()
            Menu {
                Picker("Время чтения",selection:$store.filters.length) {
                    ForEach(ClassicLength.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                Divider()
                Picker("Скорость чтения",selection:$store.pace) {
                    ForEach([100,125,150,175,200,225,250,300,350,400,500],id:\.self) { Text("\($0) слов/мин").tag($0) }
                }
            } label: {
                Label(store.filters.length.rawValue,systemImage:"clock").lineLimit(1)
                    .foregroundStyle(store.filters.length == .all ? paper.print:accent)
            }
            Menu {
                Picker("Порядок",selection:$store.filters.order) {
                    ForEach(ClassicOrder.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
            } label:{ Image(systemName:"arrow.up.arrow.down").frame(width:36,height:42) }
                .accessibilityLabel("Сортировка")
            if !store.filters.browsing {
                Button { store.filters=ClassicFilters() } label:{Image(systemName:"arrow.counterclockwise")}
                    .accessibilityLabel("Сбросить фильтры")
            }
        }.font(.subheadline)
    }

    private var empty: some View {
        VStack(spacing:16) {
            Image(systemName:"bookmark").font(.largeTitle)
            Text(store.filters.saved && store.saved.isEmpty ? "Здесь будут отложенные книги" : "Ничего не найдено")
                .font(.system(.title2,design:.serif))
            Text(store.filters.saved && store.saved.isEmpty ? "Нажмите закладку на карточке книги." : "Попробуйте другую часть названия или снимите фильтры.")
                .foregroundStyle(.secondary)
            Button("Все книги") { store.filters=ClassicFilters() }.bold()
        }.multilineTextAlignment(.center).frame(maxWidth:.infinity).padding(.vertical,54)
    }

    private func showcase(_ item: Classic) -> some View {
        HStack(spacing:18) {
            VStack(alignment:.leading,spacing:10) {
                Text("КНИГА ДНЯ").font(.caption.bold()).tracking(2.2).foregroundStyle(accent)
                Button { path=[item] } label:{
                    VStack(alignment:.leading,spacing:6) {
                        Text(item.title).font(.system(size:31,weight:.semibold,design:.serif))
                            .lineLimit(3).minimumScaleFactor(0.66)
                        Text(item.author).font(.body)
                    }.multilineTextAlignment(.leading)
                }.buttonStyle(.plain)
                Text("\(item.genre)  ·  ≈ \(item.duration(store.pace))")
                    .font(.subheadline).foregroundStyle(.secondary)
                action(item).frame(maxWidth:175).padding(.top,6)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Button { path=[item] } label:{
                ClassicCover(item:item,mono:InkMode.active).frame(width:118,height:169)
                    .shadow(color:.black.opacity(InkMode.active ? 0 : 0.24),radius:7,x:4,y:7)
                    .rotationEffect(.degrees(InkMode.active ? 0 : 5))
            }.buttonStyle(.plain).accessibilityLabel(item.title)
        }
        .padding(24)
        .background(accent.opacity(0.069),in:RoundedRectangle(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).stroke(accent.opacity(0.19),lineWidth:0.7))
    }

    private func bookmark(_ item: Classic) -> some View {
        let marked = store.saved.contains(item.id)
        return Button { store.toggle(item) } label:{
            Image(systemName:marked ? "bookmark.fill":"bookmark")
                .symbolRenderingMode(.monochrome).foregroundStyle(marked ? accent : paper.print)
                .font(.body.weight(.medium)).frame(width:38,height:40)
                .background(paper.color,in:RoundedRectangle(cornerRadius:7))
                .overlay(RoundedRectangle(cornerRadius:7).stroke(.primary.opacity(0.14)))
        }.buttonStyle(.plain).accessibilityLabel(marked ? "Убрать из отложенных":"Отложить книгу")
    }

    private func lengthBar(_ item: Classic) -> some View {
        let duration = item.minutes(store.pace)
        let fraction = min(1.0, log1p(Double(duration))/log1p(1800.0))
        return VStack(alignment:.leading,spacing:7) {
            HStack(spacing:4) {
                Text(item.genre).lineLimit(1).minimumScaleFactor(0.72)
                Spacer(minLength:0)
                Text("≈ \(item.duration(store.pace))").fixedSize().monospacedDigit()
            }.font(.caption)
            GeometryReader { geo in
                Capsule().fill(paper.print.opacity(0.13))
                    .overlay(alignment:.leading) {
                        Capsule().fill(accent.opacity(0.86)).frame(width:geo.size.width * CGFloat(fraction))
                    }
            }.frame(height:4)
        }.accessibilityElement(children:.combine)
    }

    private func tile(_ item: Classic) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Button { path = [item] } label:{
                ClassicCover(item:item,mono:InkMode.active)
                    .clipShape(RoundedRectangle(cornerRadius:3))
                    .shadow(color:.black.opacity(InkMode.active ? 0 : 0.18),radius:4,x:2,y:4)
            }.buttonStyle(.plain).accessibilityLabel("Подробнее о книге \(item.title)")
                .overlay(alignment:.topTrailing){bookmark(item).offset(x:6,y:-6)}
            Button { path = [item] } label:{
                VStack(alignment:.leading,spacing:4) {
                    Text(item.title).font(.system(.headline,design:.serif))
                        .lineLimit(2,reservesSpace:true)
                    Text(item.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth:.infinity,alignment:.leading).multilineTextAlignment(.leading)
            }.buttonStyle(.plain)
            lengthBar(item)
            action(item)
        }
    }

    private func action(_ item: Classic) -> some View {
        let book = library.books.first(where:{$0.catalogSource == item.sourceID})
        let busy = store.active?.id == item.id
        return Button {
            if let book { read(book) }
            else if busy { store.cancel() }
            else { store.download(item,into:library) }
        } label:{
            Label(book != nil ? "Читать" : (busy ? "Отменить":"Скачать"),
                  systemImage:book != nil ? "book" : (busy ? "stop.circle":"arrow.down.to.line"))
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth:.infinity,minHeight:44)
                .foregroundStyle(book != nil ? paper.color:paper.print)
                .background(book != nil ? paper.print:paper.print.opacity(0.073),
                            in:RoundedRectangle(cornerRadius:7))
        }.buttonStyle(.plain).disabled(book == nil && !busy && store.active != nil)
    }

    private func detail(_ item: Classic) -> some View {
        VStack(spacing:0) {
            HStack {
                Button { path.removeLast() } label:{Label("К каталогу",systemImage:"chevron.left")}
                Spacer()
                bookmark(item)
            }.padding(.horizontal,24).padding(.vertical,10)
            Hairline()
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    ClassicCover(item:item,mono:InkMode.active).frame(width:196,height:280)
                        .shadow(color:.black.opacity(InkMode.active ? 0 : 0.18),radius:6,x:2,y:5)
                        .frame(maxWidth:.infinity).padding(.top,6)
                    Text(item.title).font(.system(.largeTitle,design:.serif).bold())
                        .multilineTextAlignment(.center).frame(maxWidth:.infinity)
                    Button {
                        store.filters=ClassicFilters(author:item.author)
                        path.removeAll()
                    } label:{
                        Label(item.author,systemImage:"person").frame(maxWidth:.infinity)
                            .foregroundStyle(accent).font(.headline)
                    }
                    lengthBar(item)
                    Text("\(item.words.formatted()) слов  ·  \(store.pace) слов/мин  ·  \(ByteCountFormatter.string(fromByteCount:Int64(item.bytes),countStyle:.file))")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Label("Без иллюстраций · есть обложка",systemImage:"text.alignleft")
                        .font(.subheadline.weight(.medium))
                    action(item)
                    Text("Бесплатно  ·  EPUB  ·  Для чтения без интернета")
                        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth:.infinity)
                    Hairline()
                    Text("Об издании").font(.system(.title3,design:.serif).bold())
                    Text("InkMind собирает EPUB из русского текста и добавляет обложку. Деление на главы зависит от разметки оригинала. Жанр определён приблизительно. Скорость для расчёта времени меняется в меню с часами.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Link("Открыть собрание на GitHub ↗",destination:ClassicIndex.source).font(.footnote)
                    if let index = store.index {
                        let similar = index.items.filter { $0.author == item.author && $0.id != item.id }
                            .sorted { $0.words > $1.words }.prefix(4)
                        if !similar.isEmpty {
                            Hairline()
                            Text("Ещё у автора").font(.system(.title3,design:.serif).bold())
                            ForEach(similar) { other in
                                Button { path.append(other) } label:{
                                    HStack(spacing:14) {
                                        ClassicCover(item:other,mono:InkMode.active).frame(width:42,height:60)
                                        VStack(alignment:.leading,spacing:5) {
                                            Text(other.title).lineLimit(2).font(.headline)
                                            Text(other.duration(store.pace)).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName:"chevron.right")
                                    }.multilineTextAlignment(.leading)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.frame(maxWidth:550).padding(26).frame(maxWidth:.infinity)
            }
        }
    }
}
