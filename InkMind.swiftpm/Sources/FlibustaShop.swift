import SwiftUI

struct FlibustaShop: View {
    @ObservedObject var store: FlibustaStore
    @ObservedObject var library: Library
    let paper: Paper
    let accent: Color
    let read: (Book) -> Void
    @FocusState private var focused: Bool
    @StateObject private var discovery = FlibustaDiscovery()
    @State private var selected: OPDSBook?
    @State private var forum = false
    private var searching: Bool { !store.searchTerm.isEmpty }

    var body: some View {
        VStack(spacing:0) {
            ZStack {
                VStack(spacing:0) {
                    search.padding(.horizontal,22).padding(.top,12).frame(maxWidth:1120)
                    departments.padding(.horizontal,22).frame(maxWidth:1120)
                    Hairline()
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:20) {
                            if !searching && discovery.showingSnapshot {
                                HStack {
                                    if discovery.busy { ProgressView().controlSize(.small) }
                                    Text(discovery.busy ? "Сохранённая витрина · обновляю" : "Сохранённая витрина · не удалось обновить")
                                    if !discovery.busy { Button("Повторить") { discovery.load(refresh:true) }.foregroundStyle(accent) }
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                            if searching { results } else { catalog }
                        }.frame(maxWidth:1080,alignment:.leading).padding(22).frame(maxWidth:.infinity)
                    }.id(searching ? store.pageID : discovery.screen).scrollDismissesKeyboard(.interactively)
                }
                .opacity(selected == nil ? 1 : 0).allowsHitTesting(selected == nil)
                .accessibilityHidden(selected != nil)
                if let item = selected {
                    FlibustaEdition(item:item,paper:paper,accent:accent,library:library,store:store,discovery:discovery,
                                    close:{selected = nil},read:read,series:{ title,url in
                        selected = nil
                        store.reset()
                        store.query = ""
                        discovery.enter(title:title,url:url)
                    })
                    .id(item.id)
                }
            }
            transfer
        }
        .buttonStyle(.plain)
        .onAppear { if discovery.current == nil && discovery.tab == .start { discovery.open(.start) } }
        .sheet(isPresented:$forum) { FlibustaForum(paper:paper,accent:accent) }
        .sheet(item:$store.export) { export in OPDSFilePicker(export:export) }
        .alert("Не удалось скачать книгу",isPresented:Binding(
            get:{ store.downloadIssue != nil },set:{ if !$0 { store.downloadIssue = nil } })) {
                if let retry = store.retryFormat {
                    Button("Повторить \(retry.label)") { store.retry(retry,into:library) }
                }
                if let other = store.alternativeFormat {
                    Button("Скачать \(other.label)") { store.retry(other,into:library) }
                }
                Button("Закрыть",role:.cancel) {}
        } message: { Text(store.downloadIssue ?? "") }
    }

    private func switchTo(_ tab: ShopSection) {
        focused = false
        store.query = ""
        store.reset()
        discovery.open(tab)
    }

    private var departments: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:23) {
                ForEach(ShopSection.allCases,id:\.self) { tab in
                    let current = !searching && discovery.tab == tab
                    Button { switchTo(tab) } label: {
                        Label(tab.rawValue,systemImage:tab.symbol)
                            .foregroundStyle(current ? accent : paper.print)
                            .frame(minHeight:49)
                            .overlay(alignment:.bottom) {
                                if current { Rectangle().fill(accent).frame(height:2) }
                            }
                    }.accessibilityAddTraits(current ? .isSelected : [])
                }
                Button { focused = false; forum = true } label: {
                    Label("Форум",systemImage:"bubble.left.and.bubble.right").frame(minHeight:49)
                }
            }.font(.subheadline.weight(.medium))
        }
    }

    private var search: some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:14) {
                scope.frame(width:206)
                field.frame(minWidth:250)
                submit.fixedSize()
            }
            VStack(spacing:10) {
                scope
                HStack { field; submit }
            }
        }
    }

    private var scope: some View {
        Picker("Поиск по",selection:Binding(get:{store.scope},set:{ value in
            store.scope = value
            store.reset()
        })) {
            Text("Название").tag(Flibusta.Scope.books)
            Text("Автор").tag(Flibusta.Scope.authors)
        }.pickerStyle(.segmented)
    }

    private var field: some View {
        HStack(spacing:10) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField(store.scope == .books ? "Название книги" : "Фамилия или имя автора",text:$store.query)
                .focused($focused).autocorrectionDisabled().textInputAutocapitalization(.never)
                .submitLabel(.search).onSubmit { performSearch() }
            if !store.query.isEmpty {
                Button {
                    store.query = ""
                    store.reset()
                    focused = true
                } label: { Image(systemName:"xmark.circle.fill").frame(width:30,height:42) }
                    .accessibilityLabel("Очистить поиск")
            }
        }.padding(.horizontal,12).frame(minHeight:46)
            .background(paper.print.opacity(0.065),in:RoundedRectangle(cornerRadius:9))
    }

    private var submit: some View {
        Button("Найти") { performSearch() }
            .font(.subheadline.bold()).padding(.horizontal,18).frame(minHeight:46)
            .foregroundStyle(paper.color).background(paper.print,in:RoundedRectangle(cornerRadius:8))
            .disabled(Flibusta.normalized(store.query).isEmpty)
    }

    private func performSearch() {
        focused = false
        store.search()
    }

    @ViewBuilder private var catalog: some View {
        if discovery.tab == .favorites && discovery.shelves.isEmpty {
            heading("Отложено")
            if discovery.saved.isEmpty {
                ContentUnavailableView("Здесь будут отложенные книги",systemImage:"heart",
                    description:Text("Нажмите на сердечко на обложке. Эта подборка хранится на iPad."))
            } else { grid(discovery.saved) }
        } else if discovery.tab == .start && discovery.shelves.count == 1 {
            front
        } else {
            if discovery.shelves.count > 1 || discovery.tab == .favorites {
                Button { discovery.pop() } label: {
                    Label("Назад",systemImage:"chevron.left").font(.subheadline.bold()).foregroundStyle(accent)
                }
            }
            HStack {
                heading(discovery.current?.title ?? discovery.tab.rawValue)
                Spacer()
                refresh
            }
            if discovery.tab == .latest && discovery.shelves.count == 1 {
                Text("Поступления и обновления за неделю. Даты указаны по данным «Флибусты».")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button { discovery.enter(title:"Новинки по жанрам",url:Flibusta.newGenres) } label: {
                    Label("Новинки по жанрам",systemImage:"square.grid.2x2").foregroundStyle(accent)
                }
            }
            if !discovery.page.sections.isEmpty { categories(discovery.page.sections) }
            if !discovery.page.books.isEmpty {
                if discovery.page.books.contains(where:{$0.addedDay != nil}) {
                    ForEach(DatedEditions.groups(discovery.page.books)) { group in
                        Text(group.label).font(.system(.title3,design:.serif).bold())
                        grid(group.books)
                    }
                } else { grid(discovery.page.books) }
            }
            footer
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size:29,weight:.semibold,design:.serif))
            .fixedSize(horizontal:false,vertical:true)
    }

    private var refresh: some View {
        Button { discovery.load(refresh:true) } label: {
            Image(systemName:"arrow.clockwise").frame(width:44,height:44)
        }.disabled(discovery.busy).accessibilityLabel("Обновить список")
    }

    @ViewBuilder private var footer: some View {
        if discovery.busy {
            ProgressView("Получаю книги").frame(maxWidth:.infinity).padding()
        } else if let message = discovery.message {
            Text(message).font(.subheadline).foregroundStyle(.secondary)
            Button("Повторить") { discovery.load(refresh:discovery.page.next == nil) }.foregroundStyle(accent)
        } else if discovery.page.next != nil {
            Button { discovery.load() } label: {
                Label("Показать ещё",systemImage:"arrow.down").font(.headline)
                    .frame(maxWidth:.infinity,minHeight:48).contentShape(Rectangle())
            }.foregroundStyle(accent)
        } else if discovery.page.books.isEmpty && discovery.page.sections.isEmpty {
            Text("В этом разделе пока нет доступных изданий.").foregroundStyle(.secondary)
        }
    }

    private var front: some View {
        Group {
            HStack {
                Button { switchTo(.latest) } label: {
                    HStack { heading("Новинки недели"); Image(systemName:"chevron.right").foregroundStyle(accent) }
                }
                Spacer()
                refresh
            }
            if !discovery.page.books.isEmpty {
                row(discovery.page.books)
            } else { footer }
            Hairline()
            Button { switchTo(.genres) } label: {
                HStack { heading("По жанрам"); Image(systemName:"chevron.right").foregroundStyle(accent) }
            }
            if !discovery.previews.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:10) {
                        ForEach(discovery.previews) { topic in
                            Button { enter(topic) } label: {
                                Text(topic.title).font(.subheadline.weight(.medium)).padding(.horizontal,16)
                                    .frame(minHeight:43)
                                    .background(paper.print.opacity(0.06),in:Capsule())
                                    .overlay(Capsule().stroke(paper.print.opacity(0.14)))
                            }
                        }
                    }
                }
            }
            if !discovery.saved.isEmpty {
                Button { switchTo(.favorites) } label: {
                    HStack { heading("Отложено"); Image(systemName:"chevron.right").foregroundStyle(accent) }
                }
                row(Array(discovery.saved.prefix(12)))
            } else {
                Text("Поиск по названию и автору").font(.system(.title3,design:.serif).bold())
                LazyVGrid(columns:[GridItem(.adaptive(minimum:290),spacing:12)],spacing:10) {
                    suggestion("Белые ночи","Фёдор Достоевский")
                    suggestion("Палата № 6","Антон Чехов")
                    suggestion("Мёртвые души","Николай Гоголь")
                    suggestion("Анна Каренина","Лев Толстой")
                }
            }
            Text("Для поиска и загрузки книг с сайта «Флибусты» нужен интернет. Ваши заметки остаются на iPad.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func suggestion(_ title: String, _ author: String) -> some View {
        Button {
            store.query = store.scope == .authors ? author : title
            performSearch()
        } label: {
            HStack(spacing:14) {
                Rectangle().fill(accent).frame(width:3,height:43)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.system(.headline,design:.serif))
                    Text(author).font(.subheadline).foregroundStyle(.secondary)
                }.multilineTextAlignment(.leading)
                Spacer()
                Image(systemName:"arrow.up.right").font(.footnote).foregroundStyle(accent)
            }.padding(14).background(paper.print.opacity(0.04),in:RoundedRectangle(cornerRadius:7))
        }
    }

    private func enter(_ topic: OPDSSection) {
        focused = false
        discovery.enter(title:topic.title,url:topic.url)
    }

    private func categories(_ topics: [OPDSSection]) -> some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:252),spacing:14)],spacing:12) {
            ForEach(topics) { topic in
                Button { enter(topic) } label: {
                    HStack {
                        VStack(alignment:.leading,spacing:6) {
                            Text(topic.title).font(.system(.headline,design:.serif)).lineLimit(3)
                            if !topic.count.isEmpty {
                                Text(topic.count).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }.multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(accent)
                    }.padding(14).frame(maxWidth:.infinity,minHeight:79)
                        .background(paper.print.opacity(0.048),in:RoundedRectangle(cornerRadius:7))
                }
            }
        }
    }

    private func row(_ books: [OPDSBook]) -> some View {
        ScrollView(.horizontal,showsIndicators:false) {
            LazyHStack(alignment:.top,spacing:20) {
                ForEach(books) { item in tile(item).frame(width:148) }
            }.scrollTargetLayout().padding(.vertical,6)
        }.scrollTargetBehavior(.viewAligned)
    }

    private func grid(_ books: [OPDSBook]) -> some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:132,maximum:190),spacing:20,alignment:.top)],spacing:22) {
            ForEach(books) { item in tile(item) }
        }
    }

    private func tile(_ item: OPDSBook) -> some View {
        EditionTile(item:item,paper:paper,accent:accent,library:library,store:store,discovery:discovery,
                    canLoad:(selected == nil || selected?.id == item.id) && !forum && store.export == nil && store.active == nil && !store.provisional,
                    show:{ edition in focused = false; selected = edition },read:read)
    }

    @ViewBuilder private var results: some View {
        if let author = store.author {
            Button { store.back() } label: {
                Label("К списку авторов",systemImage:"chevron.left").font(.subheadline).foregroundStyle(accent)
            }
            Text(author.name).font(.system(.title2,design:.serif).bold())
        } else {
            Text("«\(store.searchTerm)»").font(.system(.title2,design:.serif).bold()).lineLimit(2)
        }
        if store.provisional {
            Text("Совпадения из уже открытых страниц").font(.footnote).foregroundStyle(.secondary)
        }
        if !store.page.authors.isEmpty {
            LazyVStack(spacing:0) {
                ForEach(store.page.authors) { author in
                    Button { focused = false; store.select(author) } label: {
                        HStack(spacing:14) {
                            Image(systemName:"person.crop.circle").font(.title2).foregroundStyle(accent)
                            VStack(alignment:.leading,spacing:5) {
                                Text(author.name).font(.system(.headline,design:.serif))
                                if !author.count.isEmpty {
                                    Text(author.count).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }.multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName:"chevron.right").font(.footnote)
                        }.padding(.vertical,15).contentShape(Rectangle())
                    }
                    Hairline()
                }
            }
        }
        if !store.page.books.isEmpty { grid(store.page.books) }
        if store.busy {
            ProgressView("Ищу в каталоге").frame(maxWidth:.infinity).padding()
        } else if let error = store.issue {
            VStack(spacing:14) {
                Text(error).multilineTextAlignment(.center)
                Button("Повторить") { store.load() }.foregroundStyle(accent).font(.headline)
            }.frame(maxWidth:.infinity).padding()
        } else if store.page.next != nil {
            Button {
                store.load()
            } label: {
                Label("Показать ещё",systemImage:"arrow.down").font(.headline)
                    .frame(maxWidth:.infinity,minHeight:48).contentShape(Rectangle())
            }.foregroundStyle(accent)
        } else if store.page.authors.isEmpty && store.page.books.isEmpty {
            ContentUnavailableView("Ничего не найдено",systemImage:"magnifyingglass",
                description:Text(store.scope == .authors ? "Попробуйте только фамилию автора." : "Попробуйте часть названия без знаков препинания."))
        }
    }

    private func installed(_ item: OPDSBook) -> Book? {
        library.books.first { $0.catalogSource == item.sourceID }
    }

    @ViewBuilder private var transfer: some View {
        if let item = store.active {
            Hairline()
            VStack(alignment:.leading,spacing:6) {
                HStack(spacing:12) {
                    VStack(alignment:.leading,spacing:3) {
                        Text(store.phase).font(.subheadline.bold())
                        Text(item.title).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                    Button { store.cancelDownload() } label: {
                        Text("Отменить").font(.subheadline.weight(.medium)).fixedSize()
                            .frame(minHeight:44).foregroundStyle(accent)
                    }.accessibilityLabel("Отменить загрузку")
                }
                EditionDownloadProgress(state:store.transferState,accent:accent,full:true)
            }.padding(.horizontal,18).padding(.top,6).padding(.bottom,12).background(paper.color)
        } else if let item = store.added, let book = installed(item) {
            Hairline()
            HStack(spacing:14) {
                Image(systemName:"checkmark.circle.fill").foregroundStyle(accent)
                VStack(alignment:.leading,spacing:4) {
                    Text("В библиотеке · Флибуста · \(book.format)").font(.subheadline.bold())
                    Text(book.title).font(.caption).lineLimit(1)
                }
                Spacer()
                Button("Читать") { store.added = nil; read(book) }.font(.headline)
                Button { store.added = nil } label: { Image(systemName:"xmark").frame(width:38,height:38) }
                    .accessibilityLabel("Скрыть уведомление")
            }.padding(.horizontal,16).padding(.vertical,10).background(paper.color)
        }
    }
}

// Only the active edition and this one status line observe the byte counter.
struct EditionDownloadProgress: View {
    @ObservedObject var state: OPDSTransferState
    let accent: Color
    var full = false

    var body: some View {
        Group {
            if let progress = state.progress {
                if full {
                    metrics(progress)
                } else {
                    HStack(spacing:7) {
                        if let fraction = progress.fraction {
                            ProgressView(value:fraction).progressViewStyle(.linear).accessibilityHidden(true)
                            Text(percent(fraction)).fixedSize()
                        } else {
                            ProgressView().controlSize(.small)
                            Text(size(Double(progress.received)))
                        }
                    }.font(.caption.weight(.semibold))
                }
            } else {
                HStack(spacing:8) {
                    ProgressView().controlSize(.small)
                    Text(full ? "Жду ответа сервера" : "Ожидание").font(.caption)
                }
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .foregroundStyle(accent).tint(accent).monospacedDigit()
        .accessibilityElement(children:.combine)
    }

    private func metrics(_ progress: OPDSProgress) -> some View {
        let fraction = progress.fraction
        let received = size(Double(progress.received))
        let amount = progress.total.map { "\(received) из \(size(Double($0)))" } ?? "Скачано \(received)"
        let speed = progress.speed > 0 && progress.speed.isFinite ? size(progress.speed) + "/с" : nil
        return VStack(alignment:.leading,spacing:5) {
            if let fraction {
                ProgressView(value:fraction).progressViewStyle(.linear).accessibilityHidden(true)
            }
            HStack(spacing:10) {
                if let fraction {
                    Text(percent(fraction)).fontWeight(.bold).fixedSize()
                } else {
                    ProgressView().controlSize(.small)
                }
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:10) {
                        Text(amount).fixedSize()
                        Spacer(minLength:0)
                        if let speed { Text(speed).fixedSize() }
                    }
                    VStack(alignment:.leading,spacing:3) {
                        Text(amount)
                        if let speed { Text(speed) }
                    }
                }.foregroundStyle(.secondary)
            }.font(.footnote.weight(.medium))
        }
    }

    private func percent(_ value: Double) -> String {
        "\(Int(min(1,max(0,value)) * 100)) %"
    }

    private func size(_ bytes: Double) -> String {
        let divisor = bytes >= 1_000_000 ? 1_000_000.0 : (bytes >= 1000 ? 1000.0 : 1.0)
        let unit = divisor == 1 ? "Б" : (divisor == 1000 ? "КБ" : "МБ")
        let value = (bytes / divisor).formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier:"ru_RU")))
        return "\(value) \(unit)"
    }
}

// Files in formats unsupported by the reader are exported through the system picker.

private struct OPDSFilePicker: UIViewControllerRepresentable {
    let export: OPDSExport
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting:[export.file],asCopy:true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
