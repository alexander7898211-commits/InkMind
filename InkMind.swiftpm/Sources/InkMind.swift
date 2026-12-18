import SwiftUI
import UniformTypeIdentifiers
import QuickLook

@main
struct InkMindApp: App {
    @StateObject private var library = Library()
    var body: some Scene {
        WindowGroup {
            #if INK_CHECK && targetEnvironment(simulator)
            if CommandLine.arguments.contains("--check-menu") {
                SimulatorMenuCheck(library:library)
            } else if let book = library.books.first { Reader(book: book) }
            #else
            LibraryMenu(library: library)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    ModelLifetime.shared.invalidate()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                    ModelLifetime.shared.invalidate()
                }
                .environment(\.locale, Locale(identifier: "ru_RU"))
            #endif
        }
    }
}

struct InkWordmark:View {
    @AppStorage("paper") private var paper=Paper.paper
    @AppStorage("eInk") private var electronic = false
    var size:CGFloat=23
    var body:some View {
        if electronic {
            HStack(spacing: 0) {
                Text("ink").font(.system(size: size * 0.79, weight: .black, design: .monospaced))
                    .tracking(-0.9).padding(.horizontal, 5).frame(height: 27)
                    .foregroundStyle(.white).background(.black)
                VStack(alignment: .leading, spacing: 0) {
                    Text("MIND").font(.system(size: 13, weight: .black, design: .monospaced)).tracking(1.7)
                    Text("E-INK").font(.system(size: 8, weight: .bold, design: .monospaced)).tracking(3.0)
                }.padding(.horizontal, 6).frame(height: 27).foregroundStyle(.black)
            }.fixedSize().background(.white).overlay(Rectangle().stroke(.black,lineWidth:1.3))
                .accessibilityElement(children: .ignore).accessibilityLabel("InkMind · E-ink")
        } else {
            standard
        }
    }
    private var standard: some View {
        HStack(alignment:.firstTextBaseline,spacing:-1.6){
            Text(verbatim:"ink").font(Font(InkSheet.penFont(size*1.52)))
            Text(verbatim:"Mind").font(.system(size:size,weight:.medium,design:.monospaced))
                .tracking(-size*0.055)
        }.fixedSize().foregroundStyle(Color.black)
            .padding(.horizontal,7)
            .background(paper == .night ? Color(white:0.93):Color.clear,in:RoundedRectangle(cornerRadius:7))
            .accessibilityElement(children:.ignore).accessibilityLabel("InkMind")
    }
}

struct Shelf: View {
    @ObservedObject private var pads=PadStore.shared
    @StateObject private var store = ClassicStore()
    @StateObject private var flibusta = FlibustaStore()
    @AppStorage("catalog.flibusta") private var remoteCatalog = false
    @State private var origin: CatalogOrigin?
    @State private var showCatalog = false
    @State private var fromCatalog: Book?
    @State private var records=false
    @ObservedObject var library: Library
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @State private var coverBook:Book?
    @State private var shelfStyle = false
    @State private var newFolder = false
    @State private var folderName = ""
    @AppStorage("emptyFolders") private var emptyFolders = Data()
    @AppStorage("shelfColumns") private var columns = 4
    @AppStorage("shelfList") private var asList = false
    @AppStorage("shelfFeatured") private var prominent = true
    @AppStorage("shelfAuthor") private var authors = true
    @AppStorage("shelfProgress") private var progress = true
    private var folders:[String] {
        let saved = (try? JSONDecoder().decode([String].self,from:emptyFolders)) ?? []
        return Set(saved + library.books.compactMap(\.collection)).filter { !$0.isEmpty }.sorted()
    }
    @State private var reader: Book?
    @State private var family:FamilyTarget?
    @State private var quick: URL?
    @State private var folder = ""
    @State private var tag = ""
    @State private var starred = false
    @State private var converting: Book?
    @StateObject private var pdfJob=PDFJob()
    @State private var showPDFJob=false
    @AppStorage("showColor") private var showColor = true
    @State private var deleting: Book?
    @State private var details: Book?
    @State private var importing = false
    @State private var settings = false
    @State private var query = ""
    @State private var revision = UUID()
    private var filtered: [Book] {
        library.books.filter { book in
            if let origin, book.catalogOrigin != origin { return false }
            if starred && book.favorite != true {return false}
            if !folder.isEmpty && book.collection != folder {return false}
            if !tag.isEmpty && !(book.tags ?? []).contains(tag) {return false}
            if query.isEmpty {return true}
            let fields=[book.title,book.author,book.collection ?? ""]+(book.tags ?? [])
            return fields.joined(separator:" ").localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if pdfJob.phase != .options,let source=pdfJob.book {
                        Button{showPDFJob=true}label:{
                            HStack(spacing:14){
                                InkGlyph("doc.richtext")
                                VStack(alignment:.leading,spacing:4){
                                    Text(pdfJob.headline).font(.headline)
                                    Text(source.title).font(.caption).lineLimit(1)
                                }
                                Spacer()
                                InkGlyph("chevron.forward")
                            }.padding(14).background(paper.print.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
                        }.buttonStyle(.plain)
                    }
                    folderBar
                    if records {
                        PadCatalog(search:$query,records:true)
                    } else { bookShelf }
                }
                .frame(maxWidth: 1050, alignment: .leading)
                .padding(.horizontal, 28).padding(.vertical, 22)
                // Constrain the books, never the paper behind the navigation bar.
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PaperStock(paper: paper).ignoresSafeArea())
            .toolbarBackground(paper.color, for: .navigationBar)
            .navigationTitle("Библиотека").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: records ? "Название, группа или текст" : "Название или автор")
            .toolbar {
                ToolbarItem(placement:.topBarLeading){InkWordmark()}
                if !records {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {shelfStyle=true} label:{Label("Вид полки",systemImage:"square.grid.2x2")}
                            .popover(isPresented:$shelfStyle) { shelfOptions }
                        Button {family=FamilyTarget(start:true)} label:{
                            Label("Синхронизировать",systemImage:"arrow.triangle.2.circlepath").labelStyle(.titleAndIcon)
                        }.disabled(library.importing)
                        Menu {
                            Toggle("Избранное",isOn:$starred)
                            Picker("Папка",selection:$folder) {
                                Text("Все папки").tag("")
                                ForEach(folders,id:\.self) { Text($0).tag($0) }
                            }
                            Picker("Метка",selection:$tag) {
                                Text("Все метки").tag("")
                                ForEach(Set(library.books.flatMap { $0.tags ?? [] }).sorted(),id:\.self) { Text($0).tag($0) }
                            }
                            Button("Сбросить фильтры") { folder = ""; tag = ""; starred = false; origin = nil }
                        } label: { Label("Фильтры",systemImage:origin != nil || !folder.isEmpty || !tag.isEmpty || starred ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") }
                        Button { settings = true } label: { Label("Настройки ИИ", systemImage: "gearshape") }
                    }
                }
            }
        }.printed(on: paper, shade: shade)
        .fullScreenCover(isPresented:$showCatalog,onDismiss:{
            if let book = fromCatalog { fromCatalog = nil; open(book) }
        }) {
            ClassicShop(store:store,flibusta:flibusta,library:library) { book in
                fromCatalog = book
                showCatalog = false
            }
        }
        .sheet(item:$coverBook) { book in CoverStudio(book:book){ revision=UUID() } }
        .onChange(of:folders) { _, names in if !names.contains(folder) { folder="" } }
        .onChange(of:folder) { _, name in if !name.isEmpty { origin = nil } }
        .onChange(of:store.lastAdded?.id) { _, id in if id != nil && origin != nil { origin = .github } }
        .onChange(of:flibusta.added?.id) { _, id in if id != nil && origin != nil { origin = .flibusta } }
        .alert("Новая папка",isPresented:$newFolder){
            TextField("Название",text:$folderName)
            Button("Создать") {
                let name = folderName.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !name.isEmpty, !reservedFolder(name) else { return }
                let saved = (try? JSONDecoder().decode([String].self,from:emptyFolders)) ?? []
                emptyFolders = (try? JSONEncoder().encode(Array(Set(saved+[name])))) ?? emptyFolders
                records=false; origin=nil; folder=""; folderName=""
            }.disabled(reservedFolder(folderName.trimmingCharacters(in:.whitespacesAndNewlines)))
            Button("Отмена",role:.cancel){}
        } message:{Text("Зажмите книгу и выберите «Переместить в папку».")}
        .quickLookPreview($quick)
        .fullScreenCover(item:$family){target in FamilyShelf(library:library,selected:target.book,start:target.start)}
        .sheet(item:$converting) { book in ConvertPad(book:book) }
        .sheet(isPresented:$showPDFJob,onDismiss:{
            if pdfJob.phase == .done {pdfJob.reset();pdfJob.book=nil}
        }){PDFConverter(job:pdfJob,library:library)}
        .sheet(item:$details) { book in BookDetails(book:book,save:library.updateDetails) }
        .sheet(isPresented: $settings) { AISettings() }
        .fullScreenCover(item: $reader, onDismiss: { revision = UUID() }) { book in
            Reader(book: book)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                records=false; origin=nil
                let current=folder
                query="";tag="";starred=false
                Task { await library.add(urls,collection:current) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { library.error = error.localizedDescription }
            }
        }
        .onOpenURL { url in
            guard url.isFileURL else { return }
            reader = nil
            records=false;origin=nil;folder="";tag="";starred=false
            query = ""
            Task { await library.add([url]) }
        }
        .alert("Библиотека", isPresented: Binding(get: { library.error != nil },
            set: { if !$0 { library.error = nil } })) {
            Button("Закрыть") { library.error = nil }
        } message: { Text(library.error ?? "") }
        .confirmationDialog("Удалить книгу и её историю с iPad?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { book in
            Button("Удалить «\(book.title)»", role: .destructive) { library.remove(book) }
            Button("Отмена", role: .cancel) {}
        }
    }

    @ViewBuilder private var bookShelf:some View {
        if origin != .flibusta { ClassicTransfer(store:store,library:library,read:open) }
        if prominent, query.isEmpty, let book = filtered.first {
            featured(book).contextMenu {
                bookActions(book)
                Button("Удалить из библиотеки", role: .destructive) { deleting = book }
            }
            Hairline()
        }
        HStack {
            Text(shelfTitle).lineLimit(1).font(.system(.title2, design: .serif))
            Text("\(filtered.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            CatalogButton {
                if let origin { remoteCatalog = origin == .flibusta }
                showCatalog = true
            }
            Button { importing = true } label: {
                ViewThatFits(in:.horizontal) {
                    Label("Добавить книги", systemImage: "plus").fixedSize().padding(.horizontal,15)
                    Image(systemName:"plus").frame(width:44)
                }.font(.subheadline.weight(.medium)).frame(minHeight: 43)
                    .foregroundStyle(paper.color).background(paper.print, in: RoundedRectangle(cornerRadius: 6))
            }.accessibilityLabel("Добавить книги из файлов").disabled(library.importing)
        }
        if library.importing { HStack { ProgressView(); Text(library.importStatus) } }
        if origin == nil && prominent && query.isEmpty && filtered.count == 1 && library.books.count == 1 {
            VStack(alignment: .leading, spacing: 10) {
                Text("Выберите одну или несколько книг в «Файлах».").font(.system(.body, design: .serif))
                Text("EPUB   ·   FB2   ·   PDF   ·   Office   ·   Фото").font(.caption).tracking(1.3)
            }.foregroundStyle(.secondary)
        } else if filtered.isEmpty {
            ContentUnavailableView(query.isEmpty ? "Пока нет книг" : "Ничего не найдено",
                                   systemImage: "books.vertical",
                                   description: Text(origin == nil ? "Проверьте фильтры или выберите документы в «Файлах»." : "Нажмите «Скачать книгу», чтобы открыть выбранный каталог."))
        } else {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:16,alignment:.top),
                                   count:asList ? 1 : columns),spacing:asList ? 16 : 26) {
                ForEach(Array(filtered.dropFirst(prominent && query.isEmpty ? 1 : 0))) { book in
                    Button { open(book) } label: { tile(book) }.buttonStyle(.plain)
                        .contextMenu {
                            bookActions(book)
                            Button("Удалить из библиотеки", role: .destructive) { deleting = book }
                        }
                }
            }
        }
    }

    private var shelfTitle: String {
        if let origin { return origin.rawValue }
        if !query.isEmpty { return "Результаты" }
        return folder.isEmpty ? "Библиотека" : folder
    }

    private func reservedFolder(_ name:String)->Bool {
        (["Все книги","Записи"] + CatalogOrigin.allCases.map(\.rawValue)).contains { name.caseInsensitiveCompare($0) == .orderedSame }
    }
    private func chip(_ name:String,_ symbol:String,_ count:Int,_ selected:Bool,_ tap:@escaping ()->Void)->some View {
        Button(action:tap) {
            HStack(spacing:8) {
                Image(systemName:symbol)
                Text(name)
                Text("\(count)").font(.caption.monospacedDigit()).opacity(0.7)
            }.padding(.horizontal,14).frame(height:44)
                .foregroundStyle(selected ? paper.color : paper.print)
                .background(selected ? paper.print : paper.print.opacity(0.06),in:RoundedRectangle(cornerRadius:7))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
    }

    private var folderBar:some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:10) {
                chip("Все книги","books.vertical",library.books.count,!records && folder.isEmpty && origin == nil) {
                    if records {query=""}
                    records=false;origin=nil;folder="";tag="";starred=false
                }
                chip("Записи","book.closed",pads.pads.count,records) {
                    if !records {query=""}
                    records=true;origin=nil
                }
                ForEach(CatalogOrigin.allCases,id:\.self) { source in
                    chip(source.rawValue,source == .github ? "books.vertical" : "globe",
                         library.books.filter { $0.catalogOrigin == source }.count,origin == source) {
                        records = false
                        origin = source
                        folder = ""
                        query = ""
                        tag = ""
                        starred = false
                    }
                }
                ForEach(folders,id:\.self) { name in
                    chip(reservedFolder(name) ? name+" · папка":name,"folder",library.books.filter{$0.collection==name}.count,!records && folder==name){
                        if records {query=""}
                        records=false;origin=nil;folder=name
                    }
                    .contextMenu {
                        if !name.isEmpty && !library.books.contains(where:{$0.collection==name}) {
                            Button("Удалить пустую папку",role:.destructive) {
                                let saved=(try? JSONDecoder().decode([String].self,from:emptyFolders)) ?? []
                                emptyFolders=(try? JSONEncoder().encode(saved.filter{$0 != name})) ?? emptyFolders
                            }
                        }
                    }
                }
                Button {newFolder=true} label:{ Image(systemName:"folder.badge.plus").frame(width:44,height:44) }
                    .accessibilityLabel("Новая папка")
            }
        }
    }

    private var shelfOptions:some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Вид полки").font(.title2)
            Picker("Раскладка",selection:$asList) { Text("Обложки").tag(false); Text("Список").tag(true) }.pickerStyle(.segmented)
            if !asList { Stepper("Книг в ряду · \(columns)",value:$columns,in:2...7) }
            Toggle("Крупная первая книга",isOn:$prominent)
            Toggle("Автор",isOn:$authors)
            Toggle("Прогресс чтения",isOn:$progress)
            if !InkMode.active { Toggle("Цветные обложки",isOn:$showColor) }
        }.padding(22).frame(width:315).printed(on:paper)
    }

    private func tile(_ book:Book)->some View {
        let layout = asList ? AnyLayout(HStackLayout(spacing:18)) : AnyLayout(VStackLayout(alignment:.leading,spacing:8))
        return layout {
            Cover(book:book).id(revision).aspectRatio(0.7,contentMode:.fit).frame(width:asList ? 73 : nil)
            VStack(alignment:.leading,spacing:5) {
                Text(book.title).font(.system(.headline,design:.serif)).lineLimit(2).multilineTextAlignment(.leading)
                if origin == nil, let source = book.catalogOrigin {
                    Text(source.rawValue).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                }
                HStack(spacing:6){
                    if book.format=="EPUB" || book.format=="PDF" {
                        Text(book.format).font(.caption2.weight(.semibold))
                            .padding(.horizontal,5).padding(.vertical,2)
                            .background(paper.print.opacity(0.08),in:RoundedRectangle(cornerRadius:4))
                            .fixedSize()
                    }
                    if authors && (!book.author.isEmpty || (book.format != "EPUB" && book.format != "PDF")) {
                        Text(book.author.isEmpty ? book.format : book.author).font(.caption).lineLimit(1)
                    }
                }.foregroundStyle(.secondary)
                if progress && book.lastRead != nil {
                    ProgressView(value:book.position / Double(max(1,book.count))).id(revision)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    @ViewBuilder private func bookActions(_ book: Book) -> some View {
        if book.format=="PDF" {
            Button{
                if pdfJob.phase == .options || pdfJob.phase == .done || pdfJob.phase == .failed {
                    pdfJob.reset();pdfJob.select(book)
                }
                showPDFJob=true
            }label:{
                Label(pdfJob.phase == .options || pdfJob.phase == .done || pdfJob.phase == .failed
                      ? "Преобразовать в EPUB":"Открыть текущее преобразование",systemImage:"doc.richtext")
            }
        }
        Button("Изменить обложку"){coverBook=book}
        Menu("Переместить в папку") {
            ForEach(folders,id:\.self) { name in
                Button(name){var next=book;next.collection=name;library.updateDetails(next)}
            }
            Button("Без папки"){var next=book;next.collection=nil;library.updateDetails(next)}
        }
        Button("Папка, метки, автор и жанр") { details = book }
        Button(book.favorite == true ? "Убрать из избранного" : "В избранное") {
            var next = book; next.favorite = book.favorite != true; library.updateDetails(next)
        }
        if !book.previewOnly {
            Button("В блокнот") { converting = book }
            Button("Повесить на стену") { WallStore.shared.put(.book(book)) }
        }
        if FileManager.default.fileExists(atPath:book.original.path) || book.format == "PDF" {
            Button{family=FamilyTarget(book:book)}label:{Label("На семейную полку",systemImage:"person.2")}
            ShareLink(item:book.shareURL) { Label("Поделиться оригиналом",systemImage:"square.and.arrow.up") }
        }
    }

    private func open(_ book: Book) {
        if book.previewOnly {
            if QLPreviewController.canPreview(book.original as NSURL) { quick = book.original }
            else { library.error = "Система не открывает файл. Сохраните копию в формате PDF, DOCX или XLSX." }
            return
        }
        library.opened(book)
        reader = book
    }

    private func featured(_ book: Book) -> some View {
        HStack(spacing: 24) {
            Button { open(book) } label: {
                Cover(book: book).id(revision).aspectRatio(0.7, contentMode: .fit).frame(maxWidth: 188)
            }.buttonStyle(.plain).accessibilityLabel(book.title)
            VStack(alignment: .leading, spacing: 10) {
                Text((book.lastRead == nil ? "НА ПОЛКЕ" : "СЕЙЧАС ЧИТАЮ")+"   ·   "+book.format+(book.catalogOrigin.map { "   ·   "+$0.rawValue } ?? ""))
                    .font(.caption2.weight(.bold)).tracking(1.7).foregroundStyle(.secondary)
                Text(book.title).font(.system(.title, design: .serif, weight: .semibold)).lineLimit(2)
                if authors && !book.author.isEmpty {
                    Text(book.author).font(.system(.subheadline, design: .serif)).lineLimit(2).foregroundStyle(.secondary)
                }
                if progress && book.lastRead != nil {
                    ProgressView(value: book.position / Double(book.count)).frame(maxWidth: 180).id(revision)
                }
                if library.books.count == 1 && book.author.contains("InkMind") {
                    Text("Коснитесь пера со звездой и обведите слово «астролябия».")
                        .foregroundStyle(.secondary).font(.subheadline)
                }
                Button { open(book) } label: {
                    Label(book.lastRead == nil ? "Читать" : "Продолжить", systemImage: "arrow.right")
                        .padding(.horizontal, 6)
                }.font(.system(.headline, design: .serif)).frame(minHeight: 44)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 16)
    }
}

struct Cover: View {
    @AppStorage("showColor") private var color = true
    let book: Book
    var original = false
    var editing = false
    @AppStorage("paper") private var paper = Paper.paper
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                if let image = UIImage(contentsOfFile: (original ? book.preview : book.displayCover).path) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: w, height: h).saturation(editing ? 1 : (color && !InkMode.active ? 0.88 : 0)).contrast(editing || color ? 1 : 0.84)
                } else {
                    paper.print.opacity(0.058)
                    Rectangle().inset(by: 7).stroke(paper.print.opacity(0.57), lineWidth: 0.6)
                    Canvas { canvas, _ in
                        let gold = paper.print
                        var sail = Path()
                        sail.move(to: CGPoint(x: w * 0.23, y: h * 0.615))
                        sail.addLine(to: CGPoint(x: w * 0.355, y: h * 0.47))
                        sail.addLine(to: CGPoint(x: w * 0.355, y: h * 0.615))
                        sail.closeSubpath()
                        canvas.fill(sail, with: .color(gold))
                        let orb = CGRect(x: w * 0.54, y: h * 0.46, width: w * 0.24, height: w * 0.24)
                        canvas.stroke(Path(ellipseIn: orb), with: .color(gold), lineWidth: 0.8)
                        for n in 0..<18 {
                            var wave = Path()
                            let y = h * 0.68 + CGFloat(n) * h * 0.012
                            wave.move(to: CGPoint(x: w * 0.12, y: y))
                            wave.addCurve(to: CGPoint(x: w * 0.88, y: y - 10),
                                          control1: CGPoint(x: w * 0.34, y: y - 18 + sin(CGFloat(n) * 0.6) * 7),
                                          control2: CGPoint(x: w * 0.7, y: y + 12 + cos(CGFloat(n) * 0.51) * 9))
                            canvas.stroke(wave, with: .color(gold.opacity(0.7)), lineWidth: 0.7)
                        }
                    }
                    VStack {
                        Text(book.format).font(.system(size: w * 0.054, weight: .semibold)).tracking(2)
                        Text(book.title).font(.system(size: w * 0.13, weight: .medium, design: .serif))
                            .minimumScaleFactor(0.65).multilineTextAlignment(.center).lineLimit(3)
                            .frame(height: h * 0.30)
                        Spacer()
                    }.padding(.top, w * 0.12).padding(.horizontal, w * 0.1)
                }
            }
            .frame(width: w, height: h).clipped()
            .overlay(Rectangle().stroke(paper.print.opacity(0.32), lineWidth: 0.6))
        }.accessibilityHidden(true)
    }
}
