import SwiftUI
import UniformTypeIdentifiers

struct ExchangePage:View {
    @ObservedObject var library:Library
    @AppStorage("paper") private var paper=Paper.paper
    @State private var show=false
    @State private var operation=""
    @State private var recovery=""
    @State private var code=""
    @State private var saved=false
    @State private var export:ExportSheet?
    @State private var busy=false
    @State private var status=""
    @State private var web=""
    @State private var team=false
    @State private var family=false
    @State private var title=""
    @State private var folder=UserDefaults.standard.data(forKey:"pad.folder")
    private func pick(_ type:String){operation=type;show=true}
    var body:some View {
        Form {
                if !status.isEmpty {Section {Text(status).textSelection(.enabled)}}
                Section("Семейная полка"){
                    Button{family=true}label:{Label("Общая библиотека на ПК",systemImage:"person.2")}
                    Text("Нажмите «Синхронизировать», чтобы найти InkMind на ПК по Wi-Fi. Передаются только оригиналы книг. У каждого свои заметки, закладки и место чтения.").font(.footnote)
                }
                Section("Файлы и облачные диски"){
                    Button("Добавить книги и документы"){pick("books")}
                    Button("Получить один блокнот · JSON"){pick("notebook")}
                    Text("В «Файлах» можно подключить iCloud Drive, Google Drive, OneDrive и Dropbox. Папки доступны, если это поддерживает выбранный сервис.").font(.footnote)
                }
                Section("Синхронизация блокнотов"){
                    Text("Сверяет все блокноты, в том числе вставные листы, с папкой InkMind-Notebooks. Это читаемые файлы JSON. Выберите свою закрытую папку. При одновременных правках останутся две версии. Удаления не переносятся.").font(.footnote)
                    Button(folder == nil ? "Выбрать папку и синхронизировать":"Сменить папку и синхронизировать"){pick("folder")}
                    if let folder {
                        Button("Синхронизировать сейчас"){
                            do{
                                var stale=false
                                let url=try URL(resolvingBookmarkData:folder,options:[],relativeTo:nil,bookmarkDataIsStale:&stale)
                                sync(url,remember:stale)
                            }catch{status="Выберите папку повторно."}
                        }
                        Button("Отключить папку"){self.folder=nil;UserDefaults.standard.removeObject(forKey:"pad.folder")}
                    }
                }
                Section("Защищённая копия"){
                    Text("В копию входят книги, заметки, рисунки, стены и статистика. Ключи сервисов и системные настройки остаются на iPad. Сохраните код отдельно. Без него восстановление невозможно.").font(.footnote)
                    Button(code.isEmpty ? "Подготовить код":"Создать другой код"){code=InkBackup.generate();saved=false}
                    if !code.isEmpty {
                        Text(code).font(.body.monospaced()).textSelection(.enabled)
                        Toggle("Код сохранён отдельно",isOn:$saved)
                        Button("Создать и передать копию"){backup()}.disabled(!saved)
                    }
                    SecureField("Код для восстановления",text:$recovery).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Добавить из копии"){pick("restore")}.disabled(recovery.isEmpty)
                    Text("Восстановление добавит отсутствующие книги и блокноты. Совпадающие записи не заменяются. Общие разделы восстанавливаются при отсутствии их файлов.").font(.footnote)
                }
                Section("Статья или запись с другого устройства"){
                    TextField("Заголовок",text:$title)
                    TextEditor(text:$web).frame(minHeight:120)
                    PasteButton(payloadType:String.self){data in web=data.joined(separator:"\n")}
                    Button("Сохранить текст в блокноты"){
                        if PadStore.shared.save(PadFile(title:title.isEmpty ? "Статья":title,pages:ReadingMaterial.chunks(web,limit:1200).map{PadPage(text:$0)})){status="Сохранено в блокнотах";web="";title=""}
                    }.disabled(web.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    Button("Slack или Miro"){team=true}
                }
            }.navigationTitle("Обмен").disabled(busy || library.importing)
                .overlay{if busy{ProgressView("Работаю с файлами…").padding(30).background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))}}
                .fullScreenCover(isPresented:$family){FamilyShelf(library:library)}
                .sheet(item:$export){SystemShare(item:$0.item)}
                .sheet(isPresented:$team){TeamSend(text:web)}
                .fileImporter(isPresented:$show,allowedContentTypes:operation=="folder" ? [.folder]:[.data],allowsMultipleSelection:operation=="books"){result in
                    do{
                        let list=try result.get()
                        guard let url=list.first else{return}
                        if operation=="folder"{sync(url,remember:true)}
                        else if operation=="restore"{restore(url)}
                        else if operation=="notebook"{
                            let access=url.startAccessingSecurityScopedResource()
                            defer{if access{url.stopAccessingSecurityScopedResource()}}
                            guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)<96_000_000 else{throw BookError.tooLarge}
                            var pad=try StudioDisk.load(PadFile.self,from:url)
                            guard PadSync.valid(pad) else{throw BookError.invalid}
                            pad.id=UUID();pad.source=nil;pad.anchor=nil;pad.section=nil
                            status=PadStore.shared.save(pad) ? "Блокнот добавлен отдельной копией.":"Не удалось сохранить блокнот."
                        }
                        else {Task{await library.add(list);status=library.error ?? "Импорт завершён. Откройте «Библиотеку»."}}
                    }catch{status=error.localizedDescription}
                }
        .scrollContentBackground(.hidden).background(PaperStock(paper:paper).ignoresSafeArea())
    }
    private func sync(_ parent:URL,remember:Bool){
        busy=true
        Task {
            defer {busy=false;PadStore.shared.reload()}
            if remember {
                let access=parent.startAccessingSecurityScopedResource()
                folder=try? parent.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil)
                UserDefaults.standard.set(folder,forKey:"pad.folder")
                if access{parent.stopAccessingSecurityScopedResource()}
            }
            let local=StudioDisk.folder("Notebooks")
            do {status=try await Task.detached{try PadSync.run(parent,local:local)}.value}
            catch{status=error.localizedDescription}
        }
    }
    private func backup(){
        busy=true
        let file=FileManager.default.temporaryDirectory.appendingPathComponent("InkMind-\(UUID().uuidString.prefix(8)).inkmind")
        let root=StudioDisk.root,key=code
        ReadingActivity.shared.flush()
        Task {
            defer {busy=false}
            do {
                var places=[String:Double]()
                for book in library.books {places[book.id.uuidString]=book.position}
                let filePosition=root.appendingPathComponent("places.json")
                try StudioDisk.save(places,to:filePosition)
                defer{try? FileManager.default.removeItem(at:filePosition)}
                try await Task.detached{try InkBackup.seal(root:root,into:file,code:key)}.value
                export=ExportSheet(item:file);status="Копия подготовлена. Сохраните её через меню обмена.";code="";saved=false
            }catch{status=error.localizedDescription}
        }
    }
    private func restore(_ file:URL){
        let key=recovery
        recovery="";busy=true
        let stage=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        Task {
            let fm=FileManager.default
            defer {busy=false;try? fm.removeItem(at:stage);PadStore.shared.reload();WallStore.shared.reload();SketchStore.shared.reload();Vocabulary.shared.reload();MindStore.shared.reload()}
            do {
                let incoming=try await Task.detached{
                    try InkBackup.unpack(file,into:stage,code:key)
                    return try StudioDisk.load([Book].self,from:stage.appendingPathComponent("library.json"))
                }.value
                let previous=Set(library.books.map(\.id))
                let added=try library.restoreBooks(incoming,from:stage)
                if let places=try? StudioDisk.load([String:Double].self,from:stage.appendingPathComponent("places.json")){
                    for book in incoming where !previous.contains(book.id) {
                        if let value=places[book.id.uuidString],value>=0 && value<Double(book.count){
                            UserDefaults.standard.set(value,forKey:book.positionKey)
                        }
                    }
                }
                let dir=stage.appendingPathComponent("Notebooks")
                if fm.fileExists(atPath:dir.path) {
                    let local=StudioDisk.folder("Notebooks")
                    try fm.createDirectory(at:local,withIntermediateDirectories:true)
                    for file in try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil) where file.pathExtension=="json" {
                        let dest=local.appendingPathComponent(file.lastPathComponent)
                        if !fm.fileExists(atPath:dest.path){try fm.moveItem(at:file,to:dest)}
                    }
                }
                var skipped=[String]()
                let mind = stage.appendingPathComponent("Mind")
                if fm.fileExists(atPath:mind.path) {
                    let local = StudioDisk.folder("Mind")
                    try fm.createDirectory(at:local,withIntermediateDirectories:true)
                    for dir in try fm.contentsOfDirectory(at:mind,includingPropertiesForKeys:nil) {
                        guard let id = UUID(uuidString:dir.lastPathComponent) else { continue }
                        let dest = local.appendingPathComponent(id.uuidString)
                        if fm.fileExists(atPath:dest.path) { skipped.append("Разум"); continue }
                        let info = try StudioDisk.load(MindSpace.self,from:dir.appendingPathComponent("space.json"))
                        guard info.id == id else { throw CocoaError(.fileReadCorruptFile) }
                        try fm.moveItem(at:dir,to:dest)
                    }
                }
                for name in ["Cards","walls.json","Sketches","Sudoku","Games","Calendar","words.json","activity.json"]{
                    let src=stage.appendingPathComponent(name),dest=StudioDisk.root.appendingPathComponent(name)
                    guard fm.fileExists(atPath:src.path) else{continue}
                    if name=="activity.json",ReadingActivity.shared.life.total.seconds==0,ReadingActivity.shared.life.total.pages==0,
                       var prior=try? StudioDisk.load(ReadingLife.self,from:src) {
                        prior.visit(Date());try StudioDisk.save(prior,to:dest)
                    }else if fm.fileExists(atPath:dest.path){
                        if (try? fm.contentsOfDirectory(atPath:dest.path).isEmpty)==true {
                            for child in try fm.contentsOfDirectory(at:src,includingPropertiesForKeys:nil){
                                try fm.moveItem(at:child,to:dest.appendingPathComponent(child.lastPathComponent))
                            }
                        }else {skipped.append(name)}
                    }else{try fm.moveItem(at:src,to:dest)}
                }
                ReadingActivity.shared.reload()
                status="Добавлено книг — \(added). Уже существовали — "+skipped.joined(separator:", ")
            }catch{status=error.localizedDescription}
        }
    }
}
