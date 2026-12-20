import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

// The selected folder may be an SMB share opened in Files. Never use the family
// book server as a default destination for personal notes.
enum MindFolder {
    static func run(_ parent: URL, space: MindSpace, assets: URL) throws -> (MindSpace,String,MindFolderReceipt) {
        guard !space.locked else { throw CocoaError(.fileReadNoPermission) }
        let access = parent.startAccessingSecurityScopedResource()
        defer { if access { parent.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let dir = parent.appendingPathComponent("InkMind-Mind",isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        guard try dir.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else { throw BookError.invalid }
        var result = space, imported = 0, exported = 0, conflicts = 0
        var issue: NSError?, failure: Error?
        let key = "mind.sync."+space.id.uuidString+"."+Data(SHA256.hash(data:Data(dir.path.utf8))).base64EncodedString()
        var prior = UserDefaults.standard.dictionary(forKey:key) as? [String:String] ?? [:]
        func digest(_ text: String) -> String { Data(SHA256.hash(data:Data(text.utf8))).base64EncodedString() }
        func raw(_ url: URL) throws -> String {
            let resource = try url.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey])
            guard resource.isSymbolicLink != true, resource.isRegularFile == true,(resource.fileSize ?? 0) <= 8_000_000 else { throw BookError.tooLarge }
            return try String(contentsOf:url,encoding:.utf8)
        }
        let index = MindIndex(space.notes)
        NSFileCoordinator().coordinate(writingItemAt:dir,options:.forMerging,error:&issue) { folder in
            do {
                let files = folder.appendingPathComponent("Files",isDirectory:true)
                try fm.createDirectory(at:files,withIntermediateDirectories:true)
                guard try files.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else { throw BookError.invalid }
                let existing = try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
                var known = Set<String>()
                var byUUID = [String:URL]()
                for url in existing where url.pathExtension == "md" {
                    let stem = url.deletingPathExtension().lastPathComponent
                    if stem.count >= 40, let id = UUID(uuidString:String(stem.suffix(36))),stem.hasSuffix(" -- "+id.uuidString) {
                        byUUID[id.uuidString] = url
                    }
                }
                for i in space.notes.indices {
                    let n = space.notes[i]
                    let id = n.id.uuidString
                    let suffix = " -- "+id+".md"
                    let url = byUUID[id] ?? folder.appendingPathComponent(MindMarkup.filename(n)+suffix)
                    known.insert(url.lastPathComponent)
                    guard n.live else { continue }
                    let markdown = MindMarkup.markdown(n,notes:index.nodes)
                    let text = fm.fileExists(atPath:url.path) ? try raw(url) : nil
                    let local = digest(markdown), remote = text.map(digest)
                    for f in n.files {
                        let dest = files.appendingPathComponent(f.key)
                        if !fm.fileExists(atPath:dest.path) { try fm.copyItem(at:assets.appendingPathComponent(f.key),to:dest) }
                    }
                    let receivedKey = "received."+id
                    if let text, remote != local, remote != prior[receivedKey] {
                        var copy = MindNote(title:n.display+" · правка с ПК",text:text,kind:"Заметка")
                        copy.links = [.init(target:n.id,label:"Версия")]
                        copy.files = n.files
                        copy.folderID = n.folderID
                        result.notes.append(copy)
                        if prior[id] != local { conflicts += 1 }
                        imported += 1
                    }
                    // Store the two baselines independently. Reading an edit from
                    // the PC must never immediately overwrite it on the next sync.
                    if text == nil || (local != prior[id] && remote == prior[receivedKey] && remote != local) {
                        try Data(markdown.utf8).write(to:url,options:.atomic)
                        prior[receivedKey] = local
                        exported += 1
                    } else { prior[receivedKey] = remote }
                    prior[id] = local
                }
                for url in existing where url.pathExtension.lowercased() == "md" && !known.contains(url.lastPathComponent) {
                    let text = try raw(url)
                    let marker = "external."+url.lastPathComponent
                    guard prior[marker] != digest(text) else { continue }
                    let title = url.deletingPathExtension().lastPathComponent
                    result.notes.append(MindNote(title:title,text:text,kind:"Заметка",source:marker))
                    prior[marker] = digest(text); imported += 1
                }
            } catch { failure = error }
        }
        if let fail = issue { throw fail }
        if let failure { throw failure }
        let state = MindFolderReceipt(key:key,prior:prior)
        let message = "На ПК — \(exported). Новых версий во входящих — \(imported). Конфликтов — \(conflicts)."
        return (result,message,state)
    }
}

struct MindFolderReceipt {
    let key: String, prior: [String:String]
}

struct MindSettings: View {
    @ObservedObject var store: MindStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = MindKind(name:"",symbol:"sparkles",tint:0)
    @State private var existing = ""
    @State private var fields = ""
    @State private var status = ""
    @State private var operation = ""
    @State private var picker = false
    @State private var busy = false
    @State private var name = ""
    @State private var template = ""
    @State private var bodyText = ""
    @State private var confirm = false
    private let symbols = ["sparkles","doc","person","house","calendar","heart","leaf","gift","briefcase","flag","building.columns","bolt","graduationcap","photo","film","music.note","book","mappin","moon","globe","camera","lightbulb","cup.and.saucer","puzzlepiece"]
    private func pick(_ action: String) { operation = action; picker = true }
    private func saveKind() {
        var next = draft
        next.name = draft.name.trimmingCharacters(in:.whitespacesAndNewlines)
        var used = Set<String>()
        next.fields = fields.components(separatedBy:",").map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty && used.insert($0).inserted }
        guard !next.name.isEmpty, !store.space.kinds.contains(where:{ $0.name == next.name && $0.name != existing }) else { status = "Такой тип уже есть или нет имени."; return }
        store.change { space in
            if let i = space.kinds.firstIndex(where:{ $0.name == existing }) {
                space.kinds[i] = next
                for j in space.notes.indices where space.notes[j].kind == existing { space.notes[j].kind = next.name }
            } else { space.kinds.append(next) }
        }
        existing = ""; fields = ""; draft = MindKind(name:"",symbol:"sparkles",tint:0); status = "Тип сохранён"
    }
    private var kinds: some View {
        Section("Свои типы и свойства") {
            Menu(existing.isEmpty ? "Новый тип" : "Изменить · "+existing) {
                Button("Новый тип") { existing = ""; fields = ""; draft = MindKind(name:"",symbol:"sparkles",tint:0) }
                ForEach(store.space.kinds) { k in
                    Button(k.name,systemImage:k.symbol) { existing = k.name; draft = k; fields = k.fields.joined(separator:", ") }
                }
            }
            TextField("Название, например «Рецепт»",text:$draft.name).disabled(MindKind.defaults.contains(where:{$0.name == existing}))
            TextField("Поля через запятую",text:$fields)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    ForEach(symbols,id:\.self) { symbol in
                        Button { draft.symbol = symbol } label: { Image(systemName:symbol).frame(width:38,height:38).background(.primary.opacity(draft.symbol == symbol ? 0.13 : 0),in:Circle()) }
                    }
                }.buttonStyle(.plain)
            }
            if !InkMode.active {
                HStack {
                    ForEach(0..<8,id:\.self) { i in
                        Button { draft.tint = i } label: {
                            Circle().fill(MindPalette.swatch(i)).frame(width:29,height:29).overlay { if i == draft.tint { Image(systemName:"checkmark").foregroundStyle(.black) } }
                        }.buttonStyle(.plain)
                    }
                }
            }
            Button("Сохранить тип") { saveKind() }
        }
    }
    private func exportVault(_ url: URL) async {
        let local = store.space, dir = store.assets
        guard !local.locked else { return }
        busy = true
        defer { busy = false }
        do {
            let count = try await Task.detached {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let fm = FileManager.default
                let folder = url.appendingPathComponent("InkMind-"+String(UUID().uuidString.prefix(8)),isDirectory:true)
                let files = folder.appendingPathComponent("Files",isDirectory:true)
                try fm.createDirectory(at:files,withIntermediateDirectories:true)
                let index = MindIndex(local.notes)
                for n in local.notes where n.live {
                    var path = folder.appendingPathComponent(MindMarkup.filename(n)+".md")
                    if fm.fileExists(atPath:path.path) { path = folder.appendingPathComponent(MindMarkup.filename(n)+"-"+n.id.uuidString+".md") }
                    let data = Data(MindMarkup.markdown(n,notes:index.nodes).utf8)
                    try data.write(to:path,options:.withoutOverwriting)
                    for item in n.files {
                        let dest = files.appendingPathComponent(item.key)
                        if !fm.fileExists(atPath:dest.path) { try fm.copyItem(at:dir.appendingPathComponent(item.key),to:dest) }
                    }
                }
                return index.nodes.count
            }.value
            status = "В новой папке сохранено записей — "+String(count)
        } catch { status = error.localizedDescription }
    }
    private func exchange(_ url: URL) async {
        let space = store.space, dir = store.assets
        busy = true
        defer { busy = false }
        do {
            let (next,message,receipt) = try await Task.detached { try MindFolder.run(url,space:space,assets:dir) }.value
            guard store.space.id == space.id, !store.closed else { return }
            if store.change({ $0 = next }) {
                UserDefaults.standard.set(receipt.prior,forKey:receipt.key)
                status = message
            }
        } catch { status = error.localizedDescription }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Пространство") {
                    TextField("Имя",text:$name)
                    Button("Переименовать") { store.change(reindex:false) { $0.name = name } }.disabled(name.trimmingCharacters(in:.whitespaces).isEmpty)
                    Button(store.space.locked ? "Снять блокировку" : "Защитить вход кодом iPad или биометрией",systemImage:"lock") { Task { await store.authenticate(toggle:true) } }
                    Text("После ухода в фон защищённое пространство закроется. На этом iPad доступ получит любой, кто может разблокировать устройство.").font(.caption)
                }
                Section("Файлы и обмен") {
                    Button("Импорт Markdown и TXT",systemImage:"doc.badge.plus") { pick("import") }
                    Button("Экспорт для Obsidian с вложениями",systemImage:"folder.badge.plus") { pick("export") }.disabled(store.space.locked)
                    Button("Обмен с папкой на ПК по Wi-Fi",systemImage:"folder") { confirm = true }.disabled(store.space.locked)
                    Text("Выбери личную папку сетевого диска через «Файлы». Внутри появится InkMind-Mind с текстами и вложениями. Изменённые на ПК тексты вернутся отдельными версиями во «Входящие». Удаление не синхронизируется. Для разных пространств используй разные папки.").font(.footnote)
                    Text("Полная защищённая копия всех пространств доступна в «Параметры → Обмен».").font(.footnote)
                    if busy { ProgressView() }
                    if !status.isEmpty { Text(status) }
                }
                kinds
                Section("Свой шаблон") {
                    TextField("Название",text:$template)
                    TextEditor(text:$bodyText).frame(minHeight:120)
                    Text("Вставь {{date}} для текущей даты. Готовые шаблоны будут доступны через «+».").font(.caption)
                    Button("Создать шаблон") {
                        if store.put(MindNote(title:template,text:bodyText,kind:"Заметка",template:true)) { template = ""; bodyText = "" }
                    }.disabled(template.isEmpty)
                }
            }.disabled(busy).navigationTitle("Настройки «Разума»")
                .toolbar { Button("Готово") { dismiss() }.disabled(busy) }
                .interactiveDismissDisabled(busy)
                .onAppear { name = store.space.name }
                .confirmationDialog("Экспортировать активные записи и вложения без шифрования в выбранную папку? Используй только личную папку.",isPresented:$confirm,titleVisibility:.visible) {
                    Button("Выбрать личную папку") { pick("folder") }
                }
                .fileImporter(isPresented:$picker,allowedContentTypes:operation != "import" ? [.folder] : [.plainText,UTType(filenameExtension:"md") ?? .text],allowsMultipleSelection:operation == "import") { result in
                    do {
                        let urls = try result.get()
                        guard let first = urls.first else { return }
                        Task {
                            if operation == "folder" { await exchange(first) }
                            else if operation == "export" { await exportVault(first) }
                            else { await store.importDocuments(urls); status = "Импорт завершён. Открой «База → Входящие»." }
                        }
                    } catch { status = error.localizedDescription }
                }
                .alert("Разум",isPresented:Binding(get:{store.issue != nil},set:{ if !$0 { store.issue = nil } })) { Button("Закрыть") {} } message: { Text(store.issue ?? "") }
        }
    }
}
