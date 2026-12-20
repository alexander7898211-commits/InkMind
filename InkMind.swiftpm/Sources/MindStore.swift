import SwiftUI
import LocalAuthentication
import UserNotifications
import UniformTypeIdentifiers

struct MindHeader: Codable, Identifiable {
    var id: UUID
    var name: String
    var locked: Bool
}

@MainActor final class MindStore: ObservableObject {
    static let shared = MindStore()
    static let root = StudioDisk.folder("Mind")
    @Published private(set) var space = MindSpace()
    @Published private(set) var available = [MindHeader]()
    @Published private(set) var closed = false
    @Published var issue: String?
    @Published private(set) var generation = UUID()
    private(set) var index = MindIndex([])
    // A visible docked editor may have a pending, debounced disk write.
    var editor: (token: UUID, flush: () -> Bool)?
    func flushEditor() -> Bool { editor?.flush() ?? true }
    private var unlocked = Set<UUID>()
    private var failed = false
    private let fm = FileManager.default
    var directory: URL { Self.root.appendingPathComponent(space.id.uuidString,isDirectory:true) }
    var assets: URL { directory.appendingPathComponent("Files",isDirectory:true) }
    func file(_ item: MindFile) -> URL { assets.appendingPathComponent(item.key) }
    private init() { reload() }

    func reload() {
        do {
            try fm.createDirectory(at:Self.root,withIntermediateDirectories:true)
            var found = [MindHeader]()
            for url in try fm.contentsOfDirectory(at:Self.root,includingPropertiesForKeys:nil) {
                guard let id = UUID(uuidString:url.lastPathComponent) else { continue }
                let file = url.appendingPathComponent("space.json")
                guard fm.fileExists(atPath:file.path) else { continue }
                let info = try StudioDisk.load(MindHeader.self,from:file)
                guard info.id == id else { throw CocoaError(.fileReadCorruptFile) }
                found.append(info)
            }
            available = found.sorted { $0.name < $1.name }
            failed = false
            let last = UserDefaults.standard.string(forKey:"mind.active")
            if let header = found.first(where:{ $0.id.uuidString == last }) ?? available.first {
                activate(header)
            } else {
                space = MindSpace()
                closed = false
                addWalls()
            }
        } catch { failed = true; closed = true; issue = "Не удалось открыть пространство. Данные не перезаписаны. " + error.localizedDescription }
    }

    func activate(_ header: MindHeader) {
        guard flushEditor() else { return }
        do {
            let path = Self.root.appendingPathComponent(header.id.uuidString).appendingPathComponent("space.json")
            let next = try StudioDisk.load(MindSpace.self,from:path)
            guard next.id == header.id else { throw CocoaError(.fileReadCorruptFile) }
            closed = next.locked && !unlocked.contains(next.id)
            space = next
            index = MindIndex(closed ? [] : next.notes)
            generation = UUID()
            UserDefaults.standard.set(next.id.uuidString,forKey:"mind.active")
        } catch { issue = error.localizedDescription }
    }
    func create(_ name: String) {
        guard flushEditor() else { return }
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty, !failed else { return }
        let new = MindSpace(name:clean)
        do {
            try StudioDisk.save(new,to:Self.root.appendingPathComponent(new.id.uuidString).appendingPathComponent("space.json"))
            let header = MindHeader(id:new.id,name:clean,locked:false)
            available.append(header)
            activate(header)
        } catch { issue = error.localizedDescription }
    }
    func secure() {
        _ = flushEditor()
        unlocked.removeAll()
        if space.locked { closed = true; index = MindIndex([]); generation = UUID() }
    }
    func authenticate(toggle: Bool = false) async {
        let id = space.id
        do {
            let ok = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Управление доступом к пространству «\(space.name)»")
            guard ok, id == space.id, !failed else { return }
            unlocked.insert(id)
            closed = false; index = MindIndex(space.notes); generation = UUID()
            if toggle { change(reindex:false) { $0.locked.toggle() } }
        } catch { issue = error.localizedDescription }
    }

    @discardableResult func change(reindex: Bool = true, _ edit: (inout MindSpace) -> Void) -> Bool {
        guard !closed, !failed else { return false }
        var copy = space
        edit(&copy)
        do {
            try StudioDisk.save(copy,to:directory.appendingPathComponent("space.json"))
            if reindex { index = MindIndex(copy.notes); generation = UUID() }
            space = copy
            let header = MindHeader(id:copy.id,name:copy.name,locked:copy.locked)
            if let i = available.firstIndex(where:{ $0.id == copy.id }) { available[i] = header }
            else { available.append(header) }
            UserDefaults.standard.set(copy.id.uuidString,forKey:"mind.active")
            return true
        } catch { issue = "Не удалось сохранить. " + error.localizedDescription; return false }
    }
    @discardableResult func put(_ note: MindNote, snapshot: Bool = true) -> Bool {
        guard change({ $0.upsert(note,snapshot:snapshot) }) else { return false }
        schedule(note)
        return true
    }
    @discardableResult func branch(_ note: MindNote, under host: UUID?) -> Bool {
        if let host, !index.canBranch(note.id,under:host) {
            issue = "Нельзя прикрепить мысль к её собственной ветке."
            return false
        }
        var child = note
        child.branchOf = host
        if host != nil { child.pin = nil }
        return put(child)
    }
    func setStatus(_ item: MindNote, to value: Int) {
        var note = item
        if value == 2 { note.complete() } else { note.status = value }
        put(note)
    }
    private func schedule(_ note: MindNote) {
        let center = UNUserNotificationCenter.current()
        let key = "mind." + space.id.uuidString + "." + note.id.uuidString
        center.removePendingNotificationRequests(withIdentifiers:[key])
        guard note.live, note.remind, note.status != 2, let date = note.due, date > Date() else { return }
        let id = space.id
        Task {
            do {
                guard try await center.requestAuthorization(options:[.alert,.sound]) else {
                    issue = "Напоминание сохранено. Разрешите уведомления InkMind в настройках iPad."; return
                }
                guard id == space.id, let saved = index.nodes[note.id], saved.remind, saved.due == date, saved.status != 2 else { return }
                let content = UNMutableNotificationContent()
                content.title = "Разум"; content.body = "Пора вернуться к запланированной задаче."; content.sound = .default
                let comps = Calendar.current.dateComponents([.year,.month,.day,.hour,.minute,.second],from:date)
                let trigger = UNCalendarNotificationTrigger(dateMatching:comps,repeats:false)
                try await center.add(UNNotificationRequest(identifier:key,content:content,trigger:trigger))
            } catch { issue = error.localizedDescription }
        }
    }

    func addWalls() {
        let boards = WallStore.shared.boards
        guard WallStore.shared.issue == nil else { issue = WallStore.shared.issue; return }
        var next = space
        var seen = Set(next.notes.map(\.id))
        do {
            for board in boards where !board.items.isEmpty {
                let fresh = board.items.filter { !next.imported.contains($0.id) && !seen.contains($0.id) }
                guard !fresh.isEmpty else { continue }
                var surface = MindSurface(title:board.title == "Кабинет" ? "Стена" : board.title)
                for obj in board.items {
                    if seen.insert(obj.id).inserted {
                        var n = MindNote(id:obj.id,title:String(obj.caption.prefix(65)),text:obj.caption,kind:obj.kind,
                                         inbox:false,book:obj.bookID,section:obj.section,offset:obj.offset)
                        for link in board.threads where link.from == obj.id {
                            n.links.append(MindArc(target:link.to,label:link.note.isEmpty ? "Связано" : link.note))
                        }
                        if let url = obj.imageURL, fm.fileExists(atPath:url.path) {
                            let file = MindFile(name:"Карточка.png")
                            try StudioDisk.write(Data(contentsOf:url),to:self.file(file))
                            n.files = [file]
                        }
                        if !next.kinds.contains(where:{ $0.name == n.kind }) { next.kinds.append(next.kind(n.kind)) }
                        next.notes.append(n); next.imported.insert(n.id)
                    }
                    surface.positions[obj.id] = MindXY(x:(obj.x-0.5)*1100,y:(obj.y-0.5)*850)
                    surface.order.append(obj.id)
                }
                if next.surfaces.count == 1 && next.surfaces[0].order.isEmpty && next.surfaces[0].ink == nil { next.surfaces = [surface] }
                else { next.surfaces.append(surface) }
            }
            change { $0 = next }
        } catch { issue = error.localizedDescription }
    }

    func erase(_ note: MindNote) {
        guard note.deleted else { return }
        if change({ s in
            s.notes.removeAll { $0.id == note.id }
            for i in s.notes.indices {
                s.notes[i].links.removeAll { $0.target == note.id }
                if s.notes[i].parent == note.id { s.notes[i].parent = nil }
                if s.notes[i].branchOf == note.id { s.notes[i].branchOf = nil }
            }
            for i in s.surfaces.indices {
                s.surfaces[i].positions[note.id] = nil
                s.surfaces[i].order.removeAll { $0 == note.id }
            }
        }) {
            let used = Set(space.notes.flatMap { $0.files + $0.history.flatMap(\.files) }.map(\.id))
            for item in note.files + note.history.flatMap(\.files) where !used.contains(item.id) {
                try? fm.removeItem(at:file(item))
            }
        }
    }

    func importDocuments(_ paths: [URL]) async {
        let target = space.id
        do {
            let received = try await Task.detached(priority:.userInitiated) { () throws -> [MindNote] in
                var items = [MindNote]()
                for url in paths {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf:url,options:.mappedIfSafe)
                    guard data.count <= 8_000_000, let text = String(data:data,encoding:.utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
                    let title = url.deletingPathExtension().lastPathComponent
                    items.append(MindNote(title:title,text:text,kind:"Заметка"))
                }
                return items
            }.value
            guard target == space.id, !closed else { return }
            change { s in
                for item in received where !s.notes.contains(where:{ $0.title == item.title && $0.text == item.text }) { s.notes.append(item) }
            }
        } catch { issue = error.localizedDescription }
    }
}
