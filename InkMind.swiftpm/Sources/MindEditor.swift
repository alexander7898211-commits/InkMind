import SwiftUI
import PencilKit
import QuickLook
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers

@MainActor private final class MindVoice: ObservableObject {
    @Published var recording = false
    private var recorder: AVAudioRecorder?
    private var file: MindFile?
    func start(folder: URL) async throws {
        guard Bundle.main.object(forInfoDictionaryKey:"NSMicrophoneUsageDescription") != nil else { throw CocoaError(.featureUnsupported) }
        guard await AVAudioApplication.requestRecordPermission() else { throw CocoaError(.fileWriteNoPermission) }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord,mode:.default,options:[.defaultToSpeaker])
        try session.setActive(true)
        let asset = MindFile(name:"Голосовая заметка.m4a")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let settings: [String:Any] = [AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:44100,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:96000]
        let result = try AVAudioRecorder(url:folder.appendingPathComponent(asset.key),settings:settings)
        guard result.record() else { throw CocoaError(.fileWriteUnknown) }
        file = asset; recorder = result; recording = true
    }
    func stop() -> MindFile? {
        guard let item = file else { return nil }
        recorder?.stop(); recorder = nil; file = nil; recording = false
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        return item
    }
}

struct MindEditor: View {
    @ObservedObject var store: MindStore
    let library: Library
    let inline: Bool
    private let origin: UUID
    @State private var session = UUID()
    @State private var addingURL = false
    @State private var address = ""
    @State private var caption = ""
    private var foreground: Color { inline ? store.space.layout.textColor : paper.print }
    private var webURL: URL? {
        let typed = address.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where:\.isWhitespace),
              let url = URL(string:typed.contains("://") ? typed : "https://"+typed),
              ["http","https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host, !host.isEmpty else { return nil }
        return url
    }
    @State private var n: MindNote
    @State private var saved: MindNote
    let locate: (UUID)->Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("paper") private var paper = Paper.paper
    @State private var section = 0
    @State private var writing = false
    @State private var drawing = false
    @State private var filePicker = false
    @State private var photo: PhotosPickerItem?
    @State private var preview: URL?
    @State private var exported: ExportSheet?
    @State private var reader: Book?
    @State private var chooser = ""
    @State private var query = ""
    @State private var relation = "Связано"
    @State private var custom = ""
    @State private var issue: String?
    @State private var remove = false
    @State private var stack = [UUID]()
    @State private var checkpoint = true
    @State private var working = false
    @StateObject private var mic = MindVoice()
    @FocusState private var focused: Bool
    private var kind: MindKind { store.space.kind(n.kind) }
    private var hasContent: Bool { !n.title.isEmpty || !n.text.isEmpty || !n.files.isEmpty || !n.fields.isEmpty }
    private var index: MindIndex { store.index }
    init(store: MindStore, library: Library, item: MindNote, inline: Bool = false, locate: @escaping (UUID)->Void) {
        self.origin = store.space.id; self.inline = inline
        self.store = store; self.library = library; self.locate = locate
        _n = State(initialValue:item); _saved = State(initialValue:item)
    }
    @discardableResult private func save() -> Bool {
        guard origin == store.space.id, !store.closed else { return false }
        guard hasContent || store.space.notes.contains(where:{$0.id == n.id}) else { return true }
        guard saved != n || !store.space.notes.contains(where:{$0.id == n.id}) else { return true }
        if inline, let latest = store.space.notes.first(where:{ $0.id == n.id }) {
            guard latest.live else { return true }
            merge(latest)
        }
        guard store.put(n,snapshot:checkpoint) else { issue = store.issue ?? "Пространство закрыто"; return false }
        if n.title != saved.title || n.text != saved.text || n.files != saved.files || n.links != saved.links { checkpoint = false }
        saved = n
        return true
    }
    // A pin, link or folder can change in the other pane while this draft has focus.
    private func merge(_ latest: MindNote) {
        if n.folderID == saved.folderID { n.folderID = latest.folderID }
        if n.favorite == saved.favorite { n.favorite = latest.favorite }
        if n.links == saved.links { n.links = latest.links }
        n.pin = latest.pin
        n.branchOf = latest.branchOf
    }
    private func flush() -> Bool {
        guard origin == store.space.id, !store.closed else { return true }
        if working { issue = "Дождись сохранения вложения."; return false }
        finishVoice()
        return save()
    }
    private func move(_ target: MindNote, back: Bool = false) {
        finishVoice()
        guard save() else { return }
        if inline { locate(target.id); return }
        if !back { stack.append(n.id) }
        n = target; saved = target; checkpoint = true; section = target.text.isEmpty ? 0 : 1
    }
    private func finishVoice() {
        if let file = mic.stop() { n.files.append(file) }
    }
    private func insert(_ s: String) {
        n.text += (n.text.isEmpty || n.text.hasSuffix("\n") ? "" : "\n") + s
        focused = true
    }
    private func attach(_ bytes: Data, _ name: String) {
        guard store.space.id == origin, !store.closed else { return }
        let asset = MindFile(name:name)
        do {
            try StudioDisk.write(bytes,to:store.file(asset)); n.files.append(asset)
        } catch { issue = error.localizedDescription }
    }
    private func addFiles(_ urls: [URL]) {
        let dir = store.assets
        working = true
        Task {
            defer { working = false }
            for url in urls {
                do {
                    let file = MindFile(name:url.lastPathComponent)
                    try await Task.detached {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                        let destination = dir.appendingPathComponent(file.key)
                        guard try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { throw CocoaError(.fileReadUnsupportedScheme) }
                        try FileManager.default.copyItem(at:url,to:destination)
                        try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:destination.path)
                    }.value
                    guard store.space.id == origin, !store.closed else { return }
                    n.files.append(file)
                    if inline { save() }
                } catch { issue = error.localizedDescription }
            }
        }
    }
    private func openBook() {
        guard let b = library.books.first(where:{$0.id == n.book}) else { issue = "Книга отсутствует в библиотеке."; return }
        if let i = n.section, (0..<b.count).contains(i) {
            let count = b.isPDF ? 1 : ((try? String(contentsOf:b.section(i),encoding:.utf8))?.utf16.count ?? 1)
            UserDefaults.standard.set(Double(i)+min(0.99999,Double(n.offset)/Double(max(1,count))),forKey:b.positionKey)
        }
        library.opened(b); reader = b
    }
    private var toolStrip: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:16) {
                Button("Сайт",systemImage:"link") { address = ""; caption = ""; addingURL = true }
                Button("Заметка",systemImage:"link.badge.plus") { chooser = "Ссылка" }
                Button("Файл",systemImage:"paperclip") { filePicker = true }
                Button("От руки",systemImage:"pencil.tip") { writing = true }
                Button("Рисунок",systemImage:"scribble") { drawing = true }
                Button(mic.recording ? "Остановить" : "Голос",systemImage:mic.recording ? "stop.circle.fill" : "mic") {
                    if mic.recording { finishVoice() }
                    else { Task { do { try await mic.start(folder:store.assets) } catch { issue = error.localizedDescription } } }
                }.foregroundStyle(mic.recording ? Color.red : foreground)
                PhotosPicker(selection:$photo,matching:.any(of:[.images,.videos])) { Label("Фото",systemImage:"photo") }
                Menu("Вставка",systemImage:"textformat") {
                    ForEach(MindMarkup.commands,id:\.name) { command in Button(command.name) { insert(command.mark) } }
                }
                Button("Вложить заметку",systemImage:"text.insert") { chooser = "Вставка" }
            }.font(inline ? .system(size:16) : .subheadline.weight(.medium)).frame(height:40).buttonStyle(.plain)
        }
    }
    @ViewBuilder private var attachments: some View {
        if !n.files.isEmpty || working {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    if working { ProgressView() }
                    ForEach(n.files) { file in
                        HStack(spacing:7) {
                            Button { preview = store.file(file) } label: {
                                Label(file.name,systemImage:"paperclip").lineLimit(1).frame(maxWidth:200)
                            }
                            Button { n.files.removeAll { $0.id == file.id } } label: { Image(systemName:"xmark.circle") }
                        }.font(.caption).padding(9).background(foreground.opacity(0.08),in:Capsule())
                    }
                }
            }.padding(.vertical,6)
        }
    }
    private var editor: some View {
        VStack(spacing:5) {
            if inline { toolStrip.labelStyle(.iconOnly).font(.body) } else { toolStrip }
            if n.text.hasSuffix("/") {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack { ForEach(MindMarkup.commands,id:\.name) { c in Button(c.name) { n.text.removeLast(); insert(c.mark) } } }.buttonStyle(.bordered)
                }
            }
            TextEditor(text:$n.text).font(.system(size:inline ? 17 : 18,design:inline ? .default : .serif)).scrollContentBackground(.hidden)
                .focused($focused).lineSpacing(6)
                .overlay(alignment:.topLeading) {
                    if n.text.isEmpty {
                        Text("Напиши мысль…\n\n/ команды   ·   #тег   ·   @имя   ·   [[связь]]")
                            .foregroundStyle(.secondary).padding(.top,9).padding(.leading,6).allowsHitTesting(false)
                    }
                }
                .onChange(of:n.text) { before,after in
                    if after.count == before.count+1 && after.hasSuffix("[[") {
                        let embed = after.hasSuffix("![[")
                        n.text.removeLast(embed ? 3 : 2)
                        chooser = embed ? "Вставка" : "Ссылка"
                    }
                }
            attachments
        }
    }
    private var properties: some View {
        Form {
            Section("Категория") {
                Picker("Тип",selection:$n.kind) { ForEach(store.space.kinds) { k in Label(k.name,systemImage:k.symbol).tag(k.name) } }
                TextField("Теги через пробел",text:$n.tags)
                Toggle("Во входящих",isOn:$n.inbox)
                Toggle("Использовать как шаблон",isOn:$n.template)
                ForEach(kind.fields,id:\.self) { key in
                    LabeledContent(key) { TextField("Значение",text:Binding(get:{ n.fields[key] ?? "" },set:{ n.fields[key] = $0 })).multilineTextAlignment(.trailing) }
                }
            }
            Section("Организация") {
                MindDestinationMenu(space:store.space,current:n.folderID) { id in n.folderID = id }
                Text(store.space.folderName(n.folderID)).font(.caption).foregroundStyle(.secondary)
                Button { chooser = "Родитель" } label: {
                    LabeledContent("В составе",value:n.parent.flatMap { index.nodes[$0]?.display } ?? "Выбрать")
                }
                if n.parent != nil { Button("Убрать из группы") { n.parent = nil } }
                Picker("Приоритет",selection:$n.priority) {
                    ForEach(MindNote.priorities.indices,id:\.self) { Text(MindNote.priorities[$0]).tag($0) }
                }
                Picker("Этап",selection:$n.status) {
                    ForEach(MindNote.stages.indices,id:\.self) { Text(MindNote.stages[$0]).tag($0) }
                }
                Toggle("Назначить срок",isOn:Binding(get:{n.due != nil},set:{ n.due = $0 ? Date().addingTimeInterval(3600) : nil }))
                if n.due != nil {
                    DatePicker("Срок",selection:Binding(get:{n.due ?? Date()},set:{n.due = $0}))
                    Toggle("Напомнить",isOn:$n.remind)
                    Picker("После выполнения",selection:$n.recurrence) {
                        Text("Завершить").tag(0); Text("На следующий день").tag(1); Text("Через неделю").tag(2); Text("Через месяц").tag(3)
                    }
                }
            }
        }.scrollContentBackground(.hidden)
    }
    private var connections: some View {
        List {
            Section("Связать с другой записью") {
                Picker("Отношение",selection:$relation) {
                    ForEach(MindArc.choices + ["Свой тип"],id:\.self) { Text($0) }
                }
                if relation == "Свой тип" { TextField("Название связи",text:$custom) }
                Button("Выбрать запись",systemImage:"link.badge.plus") { chooser = "Связать" }.disabled(relation == "Свой тип" && custom.isEmpty)
            }
            Section("Исходящие") {
                ForEach(n.links) { arc in
                    HStack {
                        Button(arc.label+" → "+(index.nodes[arc.target]?.display ?? "В корзине")) {
                            if let other = index.nodes[arc.target] { move(other) }
                        }
                        Spacer()
                        Button(role:.destructive) { n.links.removeAll { $0 == arc } } label: { Image(systemName:"minus.circle") }
                    }.buttonStyle(.borderless)
                }
                ForEach(index.outgoing[n.id] ?? []) { e in
                    if !n.links.contains(where:{ $0.label == e.label && $0.target == e.to }), let other = index.nodes[e.to] {
                        Button(e.label+" → "+other.display) { move(other) }
                    }
                }
            }
            Section("Обратные ссылки") {
                ForEach(index.incoming[n.id] ?? []) { e in
                    if let other = index.nodes[e.from] { Button(other.display+" → "+e.label) { move(other) } }
                }
            }
            if let missing = index.missing[n.id] {
                Section("Нет однозначной ссылки") {
                    ForEach(Set(missing).sorted(),id:\.self) { name in
                        if index.ambiguous.contains(MindSpace.canonical(name)) { Text("Несколько записей «\(name)». Выбери нужную вручную.") }
                        else { Button("Создать «\(name)»") { move(MindNote(title:name)) } }
                    }
                }
            }
        }.scrollContentBackground(.hidden)
    }
    private var picker: some View {
        NavigationStack {
            List(store.space.notes.filter { $0.live && $0.id != n.id && $0.matches(query) }) { other in
                Button {
                    if chooser == "Родитель" {
                        if store.space.permitsParent(other.id,for:n.id) { n.parent = other.id }
                        else { issue = "Нельзя вложить запись в саму себя." }
                    } else if chooser == "Связать" {
                        let arc = MindArc(target:other.id,label:relation == "Свой тип" ? custom : relation)
                        if !n.links.contains(arc) { n.links.append(arc) }
                    } else { n.text += (chooser == "Вставка" ? "!" : "") + "[[\(other.display)]]" }
                    chooser = ""; query = ""
                } label: { Label(other.display,systemImage:store.space.kind(other.kind).symbol) }
            }.searchable(text:$query,prompt:"Поиск по записям").navigationTitle(chooser)
                .toolbar { Button("Закрыть") { chooser = "" } }
        }
    }
    private var history: some View {
        let revisions = store.space.notes.first(where:{$0.id == n.id})?.history ?? []
        return List {
            if revisions.isEmpty { Text("Здесь сохраняются предыдущие версии текста, связей и вложений. До 20 версий.") }
            ForEach(revisions) { rev in
                VStack(alignment:.leading,spacing:9) {
                    Text(rev.date.formatted()).font(.caption)
                    Text(rev.title).font(.headline)
                    Text(rev.text).lineLimit(6)
                    Button("Восстановить") {
                        checkpoint = true
                        n.title = rev.title; n.text = rev.text; n.files = rev.files; n.links = rev.links; section = 0
                    }
                }.padding(.vertical,6)
            }
        }.scrollContentBackground(.hidden)
    }
    @ViewBuilder private var contents: some View {
        switch section {
        case 1:
            MindPreview(note:$n,index:index,open:{move($0)})
            attachments
        case 2: properties
        case 3: connections
        case 4: history
        default: editor
        }
    }
    @ViewBuilder private var actions: some View {
        ShareLink(item:MindMarkup.markdown(n,notes:index.nodes)) { Label("Поделиться текстом",systemImage:"square.and.arrow.up") }
        if !store.space.locked {
            Button("Файл Markdown",systemImage:"doc") {
                if let url = MindMarkup.export(n,notes:index.nodes) { exported = ExportSheet(item:url) }
                else { issue = "Не удалось создать файл Markdown." }
            }
        }
        Button("В корзину",systemImage:"trash",role:.destructive) { remove = true }
    }
    private var docked: some View {
        VStack(spacing:4) {
            HStack(spacing:5) {
                Image(systemName:"folder").font(.caption)
                Text(store.space.folderName(n.folderID))
                    .truncationMode(.head).font(.caption).lineLimit(1).opacity(0.78)
                Spacer(minLength:0)
                Button { n.favorite.toggle() } label: { Image(systemName:n.favorite ? "bookmark.fill" : "bookmark").frame(width:30,height:38) }
                    .accessibilityLabel("Избранное")
                Button { section = section == 0 ? 1 : 0 } label: {
                    Image(systemName:section == 0 ? "book" : "square.and.pencil").frame(width:32,height:38)
                }.accessibilityLabel(section == 0 ? "Просмотр и ссылки" : "Редактировать")
                Menu {
                    Button("Текст",systemImage:"pencil") { section = 0 }
                    Button("Просмотр",systemImage:"book") { section = 1 }
                    Button("Свойства",systemImage:"slider.horizontal.3") { section = 2 }
                    Button("Связи",systemImage:"link") { section = 3 }
                    Button("История",systemImage:"clock.arrow.circlepath") { section = 4 }
                    MindDestinationMenu(space:store.space,current:n.folderID) { id in n.folderID = id; save() }
                    Divider()
                    actions
                } label: { Image(systemName:"ellipsis").frame(width:32,height:38) }.accessibilityLabel("Меню заметки")
            }.font(.system(size:16)).buttonStyle(.plain)
            TextField("Название",text:$n.title,axis:.vertical).textFieldStyle(.plain).lineLimit(1...3)
                .font(.system(size:26,weight:.bold)).padding(.top,8).padding(.leading,4)
            if n.book != nil { Button("К источнику в книге",systemImage:"book") { openBook() }.font(.caption) }
            contents
        }.padding(.horizontal,17).padding(.bottom,10).frame(maxWidth:780,maxHeight:.infinity,alignment:.top)
            .frame(maxWidth:.infinity).foregroundStyle(foreground)
            .background(store.space.layout.surface).tint(store.space.layout.accent)
            .onAppear { store.editor = (session,flush) }
            #if INK_CHECK
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("MindTestEdit"))) { message in
                if let text = message.object as? String { n.text = text }
            }
            #endif
            .onDisappear { if store.editor?.token == session { store.editor = nil } }
            .onChange(of:store.generation) { _,_ in
                guard store.space.id == origin, let latest = store.index.nodes[n.id] else { return }
                if saved == n { n = latest; saved = latest }
                else { merge(latest) }
            }
    }
    private var shell: some View {
        NavigationStack {
            VStack(spacing:10) {
                HStack {
                    Image(systemName:kind.symbol)
                    TextField("Название",text:$n.title).font(.system(.title,design:.serif,weight:.medium))
                    Button { n.favorite.toggle() } label: { Image(systemName:n.favorite ? "star.fill" : "star") }
                }
                Picker("",selection:$section) {
                    Text("Текст").tag(0); Text("Вид").tag(1); Text("Поля").tag(2); Text("Связи").tag(3); Text("История").tag(4)
                }.pickerStyle(.segmented)
                if n.book != nil { Button("К источнику в книге",systemImage:"book") { openBook() }.font(.caption) }
                contents
            }.padding(.horizontal,20).padding(.bottom,12).background(paper.color)
                .navigationTitle(n.template ? "Шаблон" : n.kind).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.topBarLeading) {
                        HStack {
                            if !stack.isEmpty {
                                Button { if let id = stack.popLast(),let target = index.nodes[id] { move(target,back:true) } } label: { Image(systemName:"chevron.left") }
                            }
                            Button { if save() { dismiss(); locate(n.id) } } label: { Image(systemName:"cube.transparent") }.disabled(!hasContent)
                        }
                    }
                    ToolbarItem(placement:.topBarTrailing) {
                        HStack {
                            Menu {
                                actions
                            } label: { Image(systemName:"ellipsis.circle") }
                            Button("Готово") { finishVoice(); if save() { dismiss() } }.disabled(working)
                        }
                    }
                }
        }.tint(paper.print).foregroundStyle(paper.print)
    }
    var body: some View {
        Group {
            if inline { docked }
            else { shell.interactiveDismissDisabled(working || mic.recording || saved != n) }
        }
            .alert("Ссылка на сайт",isPresented:$addingURL) {
                TextField("Адрес сайта",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Подпись",text:$caption)
                Button("Добавить") {
                    if let url = webURL {
                        let label = (caption.isEmpty ? url.host ?? "Сайт" : caption).replacingOccurrences(of:"]",with:"\\]").replacingOccurrences(of:"[",with:"\\[")
                        let target = url.absoluteString.replacingOccurrences(of:"(",with:"%28").replacingOccurrences(of:")",with:"%29")
                        insert("[\(label)](\(target))")
                    }
                }.disabled(webURL == nil)
                Button("Отмена",role:.cancel) {}
            } message: { Text("В режиме просмотра по ссылке можно перейти на сайт.") }
            .sheet(isPresented:$writing) { WriteText(context:PenContext(preceding:n.text)) { insert($0) } }
            .sheet(isPresented:Binding(get:{!chooser.isEmpty},set:{ if !$0 { chooser = "" } })) { picker }
            .fullScreenCover(isPresented:$drawing) {
                StickerEditor(mark:nil,title:"Рисунок") { data in
                    if let d = try? PKDrawing(data:data), let bytes = SketchRenderer.image(d,limit:1800,paper:true)?.pngData() { attach(bytes,"Рисунок.png") }
                } remove: {}
            }
            .fullScreenCover(item:$reader) { Reader(book:$0) }
            .sheet(item:$exported) { out in SystemShare(item:out.item) }
            .quickLookPreview($preview)
            .fileImporter(isPresented:$filePicker,allowedContentTypes:[.data],allowsMultipleSelection:true) { result in
                do { addFiles(try result.get()) } catch { issue = error.localizedDescription }
            }
            .onChange(of:photo) { _,picked in
                guard let picked else { return }
                working = true
                Task {
                    defer { working = false; photo = nil }
                    do {
                        if let bytes = try await picked.loadTransferable(type:Data.self) {
                            let ext = picked.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                            attach(bytes,"Медиа."+ext)
                            if inline { save() }
                        }
                    } catch { issue = error.localizedDescription }
                }
            }
            .task(id:n) {
                guard n != saved else { return }
                do { try await Task.sleep(for:.milliseconds(800)) } catch { return }
                save()
            }
            .onChange(of:section) { _,_ in save() }
            .onChange(of:phase) { _,p in if p != .active { finishVoice(); save() } }
            .onDisappear { finishVoice(); save() }
            .confirmationDialog("Переместить запись в корзину?",isPresented:$remove,titleVisibility:.visible) {
                Button("В корзину",role:.destructive) { n.deleted = true; if save() && !inline { dismiss() } }
            }
            .alert("Запись",isPresented:Binding(get:{issue != nil},set:{if !$0 {issue = nil}})) { Button("Закрыть") {} } message: { Text(issue ?? "") }
    }
}
