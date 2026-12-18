import SwiftUI

struct FlibustaShop: View {
    @ObservedObject var store: FlibustaStore
    @ObservedObject var library: Library
    let paper: Paper
    let accent: Color
    let read: (Book) -> Void
    @FocusState private var focused: Bool
    private let columns = [GridItem(.adaptive(minimum:365),spacing:18,alignment:.top)]

    var body: some View {
        VStack(spacing:0) {
            search.padding(.horizontal,22).padding(.vertical,14).frame(maxWidth:1120)
            Hairline()
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    if store.searchTerm.isEmpty {
                        suggestions
                    } else {
                        results
                    }
                }.frame(maxWidth:1080,alignment:.leading).padding(22).frame(maxWidth:.infinity)
            }.id(store.pageID).scrollDismissesKeyboard(.interactively)
            transfer
        }
        .buttonStyle(.plain)
        .sheet(item:$store.export) { export in OPDSFilePicker(export:export) }
        .alert("Не удалось скачать книгу",isPresented:Binding(
            get:{ store.downloadIssue != nil },set:{ if !$0 { store.downloadIssue = nil } })) {
                Button("Закрыть",role:.cancel) {}
        } message: { Text(store.downloadIssue ?? "") }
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

    private var suggestions: some View {
        VStack(alignment:.leading,spacing:20) {
            Text("Флибуста").font(.system(size:36,weight:.semibold,design:.serif))
            Text("Найдите издание и скачайте его на полку. Для поиска и обложек нужен интернет.")
                .foregroundStyle(.secondary)
            Hairline()
            Text(store.scope == .books ? "Найти по названию" : "Найти по автору")
                .font(.system(.title3,design:.serif).bold())
            LazyVGrid(columns:columns,spacing:14) {
                suggestion("Белые ночи","Фёдор Достоевский")
                suggestion("Палата № 6","Антон Чехов")
                suggestion("Мёртвые души","Николай Гоголь")
                suggestion("Анна Каренина","Лев Толстой")
            }
            Text("Запросы отправляются в каталог «Флибусты». Книги и заметки с iPad туда не передаются.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func suggestion(_ title: String, _ author: String) -> some View {
        let byName = store.scope == .authors
        return Button {
            store.query = byName ? author : title
            performSearch()
        } label: {
            HStack(spacing:15) {
                Rectangle().fill(accent).frame(width:3,height:50)
                VStack(alignment:.leading,spacing:6) {
                    Text(byName ? author : title).font(.system(.headline,design:.serif))
                    Text(byName ? title : author).font(.subheadline).foregroundStyle(.secondary)
                }.multilineTextAlignment(.leading)
                Spacer()
                Image(systemName:"arrow.up.right").font(.footnote).foregroundStyle(accent)
            }.padding(16).background(paper.print.opacity(0.04),in:RoundedRectangle(cornerRadius:8))
        }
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
        if !store.page.authors.isEmpty {
            LazyVStack(spacing:0) {
                ForEach(store.page.authors) { author in
                    Button { focused = false; store.select(author) } label: {
                        HStack(spacing:14) {
                            Image(systemName:"person.crop.circle").font(.title2).foregroundStyle(accent)
                            VStack(alignment:.leading,spacing:5) {
                                Text(author.name).font(.system(.headline,design:.serif))
                                Text(author.count).font(.subheadline).foregroundStyle(.secondary)
                            }.multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName:"chevron.right").font(.footnote)
                        }.padding(.vertical,15).contentShape(Rectangle())
                    }
                    Hairline()
                }
            }
        }
        LazyVGrid(columns:columns,spacing:18) {
            ForEach(store.page.books) { item in
                OPDSCard(item:item,paper:paper,accent:accent,
                    installed:installed(item),busy:store.active != nil,
                    download:{ store.download(item,format:$0,into:library) },read:read)
            }
        }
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
            HStack(spacing:12) {
                ProgressView()
                VStack(alignment:.leading,spacing:4) {
                    Text(store.phase).font(.subheadline.bold())
                    Text(item.title).font(.caption).lineLimit(1)
                }
                Spacer()
                Button("Отменить") { store.cancelDownload() }
            }.padding(14).background(paper.color)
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

private struct OPDSCard: View {
    let item: OPDSBook
    let paper: Paper
    let accent: Color
    let installed: Book?
    let busy: Bool
    let download: (OPDSFormat) -> Void
    let read: (Book) -> Void
    @State private var expanded = false
    @State private var cover: UIImage?

    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            Button { expanded.toggle() } label: {
                VStack(alignment:.leading,spacing:12) {
                    HStack(alignment:.top,spacing:14) {
                        poster
                        VStack(alignment:.leading,spacing:7) {
                            Text(item.title).font(.system(.title3,design:.serif).weight(.semibold))
                                .lineLimit(expanded ? nil : 3)
                            if !item.author.isEmpty {
                                Text(item.author).font(.subheadline).lineLimit(expanded ? nil : 2)
                            }
                            Text([item.genre,item.year,item.language.uppercased()].filter{!$0.isEmpty}.joined(separator:" · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(expanded ? nil : 2)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                    if !item.blurb.isEmpty {
                        Text(item.blurb).font(.subheadline).lineSpacing(2).lineLimit(expanded ? nil : 3)
                            .fixedSize(horizontal:false,vertical:true)
                    } else if expanded {
                        Text("В каталоге нет аннотации к этому изданию.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if expanded && !item.formats.isEmpty {
                        Text(item.formats.map(\.label).joined(separator:" · ")).font(.caption.bold())
                    }
                    Label(expanded ? "Свернуть" : "Подробнее",systemImage:expanded ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.medium)).foregroundStyle(accent)
                }.multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            Hairline()
            actions
        }.padding(15)
            .background(paper.color.opacity(0.55),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(paper.print.opacity(0.20),lineWidth:0.8))
            .task(id:item.cover) {
                cover = OPDSArtwork.cached(item.cover)
                if cover == nil {
                    let image = await OPDSArtwork.thumbnail(item.cover)
                    if !Task.isCancelled { cover = image }
                }
            }
    }

    private var poster: some View {
        ZStack {
            paper.print.opacity(0.07)
            if let cover {
                Image(uiImage:cover).resizable().scaledToFit().saturation(InkMode.active ? 0 : 1)
            } else {
                VStack(spacing:10) {
                    Image(systemName:"book.closed").font(.title2)
                    Text(item.title).font(.system(.caption,design:.serif).bold())
                        .lineLimit(4).multilineTextAlignment(.center)
                }.padding(8).foregroundStyle(accent)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .overlay(Rectangle().stroke(accent.opacity(0.4)).padding(5))
            }
        }.frame(width:96,height:141).clipShape(RoundedRectangle(cornerRadius:2))
            .shadow(color:.black.opacity(InkMode.active ? 0 : 0.13),radius:3,x:1,y:3)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var actions: some View {
        if let installed {
            Button { read(installed) } label: {
                Label("Читать · \(installed.format)",systemImage:"book.fill")
                    .font(.subheadline.bold()).foregroundStyle(accent).frame(minHeight:44)
            }
        } else if let first = item.formats.first {
            HStack {
                Button { download(first) } label: {
                    Label(first.external ? "\(first.label) в «Файлы»" : "Скачать \(first.label)",
                          systemImage:first.external ? "square.and.arrow.down" : "arrow.down.circle")
                        .font(.subheadline.bold()).foregroundStyle(accent).frame(minHeight:44)
                }
                Spacer()
                if item.formats.count > 1 {
                    Menu {
                        ForEach(item.formats,id:\.self) { format in
                            Button(format.external ? "\(format.label) в «Файлы»" : "\(format.label) в библиотеку") {
                                download(format)
                            }
                        }
                    } label: {
                        Label("Форматы",systemImage:"chevron.down").font(.footnote).frame(minHeight:44)
                    }
                }
            }.disabled(busy)
        } else {
            Text("Нет доступного файла").font(.footnote).foregroundStyle(.secondary).frame(minHeight:44)
        }
    }
}

private struct OPDSFilePicker: UIViewControllerRepresentable {
    let export: OPDSExport
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting:[export.file],asCopy:true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
