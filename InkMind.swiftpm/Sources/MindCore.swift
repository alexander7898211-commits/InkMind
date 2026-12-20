import Foundation

struct MindKind: Codable, Hashable, Identifiable {
    var name: String
    var symbol: String
    var tint: Int
    var fields = [String]()
    var id: String { name }
    static let defaults: [Self] = [
        .init(name:"Мысль",symbol:"sparkles",tint:0),
        .init(name:"Заметка",symbol:"doc.text",tint:1),
        .init(name:"Проект",symbol:"square.stack.3d.up",tint:2,fields:["Цель","Результат"]),
        .init(name:"Задача",symbol:"checkmark.circle",tint:3),
        .init(name:"Человек",symbol:"person",tint:4,fields:["Роль","Контакт"]),
        .init(name:"Место",symbol:"mappin",tint:5,fields:["Адрес"]),
        .init(name:"Книга",symbol:"book",tint:6,fields:["Автор"]),
        .init(name:"Цитата",symbol:"quote.opening",tint:2),
        .init(name:"Статья",symbol:"newspaper",tint:3,fields:["Автор"]),
        .init(name:"Дневник",symbol:"calendar",tint:4),
        .init(name:"Фильм",symbol:"film",tint:7,fields:["Режиссёр","Год"]),
        .init(name:"Музыка",symbol:"music.note",tint:0,fields:["Исполнитель"]),
        .init(name:"Ссылка",symbol:"link",tint:5),
        .init(name:"Рисунок",symbol:"pencil.tip",tint:6),
        .init(name:"Аудио",symbol:"waveform",tint:4),
        .init(name:"Фото",symbol:"photo",tint:1),
        .init(name:"Документ",symbol:"doc",tint:0),
        .init(name:"Знание",symbol:"lightbulb",tint:2),
        .init(name:"Персонаж",symbol:"person.crop.square",tint:7),
        .init(name:"Ответ ИИ",symbol:"wand.and.stars",tint:5)
    ]
}

struct MindArc: Codable, Hashable, Identifiable {
    var target: UUID
    var label: String
    var id: Self { self }
    static let choices = ["Связано","Часть","Источник","Пример","Вдохновение","Противоречие","Гипотеза","Продолжение","Основано на","Зависит от"]
}

struct MindFile: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var ext: String {
        let suffix = (name as NSString).pathExtension.lowercased()
        return !suffix.isEmpty && suffix.count <= 12 && suffix.allSatisfy({ $0.isLetter || $0.isNumber }) ? suffix : "dat"
    }
    var key: String { id.uuidString + "." + ext }
}

struct MindRevision: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var title: String
    var text: String
    var links: [MindArc]
    var files: [MindFile]
}

struct MindNote: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var text = ""
    var kind = "Мысль"
    var tags = ""
    var fields = [String:String]()
    var links = [MindArc]()
    var files = [MindFile]()
    var created = Date()
    var modified = Date()
    var due: Date?
    var remind = false
    var recurrence = 0
    var status = 0
    var priority = 0
    var inbox = true
    var favorite = false
    var deleted = false
    var template = false
    var history = [MindRevision]()
    var aliases: [String]?
    var pin: SIMD3<Float>?
    var book: UUID?
    var section: Int?
    var offset = 0
    var source: String?
    var parent: UUID?
    var branchOf: UUID?
    var folderID: UUID?
    var display: String {
        let t = title.trimmingCharacters(in:.whitespacesAndNewlines)
        if !t.isEmpty { return t }
        return text.split(whereSeparator:\.isNewline).first.map { String($0.prefix(65)) } ?? "Без названия"
    }
    var revision: MindRevision { .init(date:modified,title:title,text:text,links:links,files:files) }
    var live: Bool { !deleted && !template }
    static let stages = ["В планах","В работе","Готово"]
    static let priorities = ["Обычный","Важный","Срочный"]
    var isTask: Bool { kind == "Задача" || kind == "Проект" || due != nil }
    mutating func complete(now: Date = Date(), calendar: Calendar = .current) {
        status = 2
        guard recurrence > 0, let date = due else { return }
        let unit: Calendar.Component = recurrence == 1 ? .day : recurrence == 2 ? .weekOfYear : .month
        let n = max(1,calendar.dateComponents([unit],from:date,to:now).value(for:unit) ?? 1)
        if let next = calendar.date(byAdding:unit,value:n,to:date) {
            due = next > now ? next : calendar.date(byAdding:unit,value:1,to:next)
            status = 0
        }
    }
    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let full = [title,text,tags,kind,fields.values.joined(separator:" "),files.map(\.name).joined(separator:" ")].joined(separator:" ")
        return query.split(whereSeparator:\.isWhitespace).allSatisfy { full.localizedCaseInsensitiveContains(String($0)) }
    }
    func duplicate() -> MindNote {
        var copy = self
        copy.id = UUID(); copy.title = ""; copy.template = false; copy.history = []; copy.inbox = true
        copy.source = nil; copy.pin = nil; copy.aliases = nil; copy.branchOf = nil; copy.created = Date(); copy.modified = copy.created
        copy.text = text.replacingOccurrences(of:"{{date}}",with:Date().formatted(date:.numeric,time:.omitted))
        return copy
    }
}

struct MindLayout: Codable, Equatable {
    var labels = true, arrows = false, forces = true, isolated = true, stars = false // legacy key for 0.6.0 readers
    var size = 1.0, width = 1.0, attraction = 0.6
    var backgroundRGB: Int?
    static let graphite = 0x1D1D1D
    var background: Int {
        guard let value = backgroundRGB, (0...0xFFFFFF).contains(value) else { return Self.graphite }
        return value
    }
    var dark: Bool {
        func linear(_ byte: Int) -> Double {
            let v = Double(byte & 255) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let rgb = background
        return 0.2126*linear(rgb >> 16) + 0.7152*linear(rgb >> 8) + 0.0722*linear(rgb) < 0.179
    }
}

struct MindDirectory: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var parent: UUID?
}

extension MindSpace {
    var directories: [MindDirectory] { folders ?? [] }
    func path(to folder: UUID?) -> [MindDirectory] {
        var seen = Set<UUID>(), path = [MindDirectory](), cursor = folder
        while let id = cursor {
            guard seen.insert(id).inserted, let item = directories.first(where:{ $0.id == id }) else { return [] }
            path.append(item)
            cursor = item.parent
        }
        return path.reversed()
    }
    func folderName(_ folder: UUID?) -> String {
        ([name] + path(to:folder).map(\.name)).joined(separator:" / ")
    }
    mutating func setFolder(_ folder: MindDirectory) -> Bool {
        var updated = folder
        updated.name = updated.name.trimmingCharacters(in:.whitespacesAndNewlines)
        let ancestors = path(to:updated.parent)
        guard !updated.name.isEmpty, !updated.name.contains("/"), !updated.name.contains("\\"),
              updated.parent == nil || !ancestors.isEmpty, !ancestors.contains(where:{ $0.id == updated.id }),
              !directories.contains(where:{ $0.id != updated.id && $0.parent == updated.parent && Self.canonical($0.name) == Self.canonical(updated.name) })
        else { return false }
        folders = directories.filter { $0.id != updated.id } + [updated]
        return true
    }
    // Promote the contents, preserving identities, even for notes currently in the trash.
    mutating func dissolveFolder(_ id: UUID) {
        guard let item = directories.first(where:{ $0.id == id }) else { return }
        var rest = directories.filter { $0.id != id }
        var taken = Set(rest.filter { $0.parent == item.parent }.map { Self.canonical($0.name) })
        for i in rest.indices where rest[i].parent == id {
            rest[i].parent = item.parent
            let name = rest[i].name
            var number = 2
            while !taken.insert(Self.canonical(rest[i].name)).inserted {
                rest[i].name = name + " " + String(number)
                number += 1
            }
        }
        folders = rest
        for i in notes.indices where notes[i].folderID == id { notes[i].folderID = item.parent }
    }
}
struct MindXY: Codable { var x: Double, y: Double }
struct MindSurface: Codable, Identifiable {
    var id = UUID()
    var title = "Холст"
    var style = 0
    var positions = [UUID:MindXY]()
    var order = [UUID]()
    var ink: Data?
}
struct MindSpace: Codable, Identifiable {
    var id = UUID()
    var name = "Личное"
    var locked = false
    var kinds = MindKind.defaults
    var notes = [MindNote]()
    var surfaces = [MindSurface()]
    var layout = MindLayout()
    var imported = Set<UUID>()
    var folders: [MindDirectory]?
    func kind(_ name: String) -> MindKind { kinds.first { $0.name == name } ?? .init(name:name,symbol:"circle",tint:0) }
    static func canonical(_ s: String) -> String {
        s.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
    }
    mutating func upsert(_ incoming: MindNote, snapshot: Bool = true) {
        var note = incoming
        note.modified = Date()
        if let i = notes.firstIndex(where:{ $0.id == note.id }) {
            let old = notes[i]
            note.history = old.history
            note.aliases = old.aliases
            if snapshot, !old.title.isEmpty, Self.canonical(old.title) != Self.canonical(note.title) {
                note.aliases = Array(Set((old.aliases ?? []) + [old.title])).sorted()
            }
            if snapshot && (old.title != note.title || old.text != note.text || old.links != note.links || old.files != note.files) {
                note.history.insert(old.revision,at:0)
                note.history = Array(note.history.prefix(20))
            }
            notes[i] = note
        } else { notes.append(note) }
    }
    func permitsParent(_ parent: UUID, for id: UUID) -> Bool {
        var cursor: UUID? = parent
        var seen = Set([id])
        while let key = cursor {
            if !seen.insert(key).inserted { return false }
            cursor = notes.first(where:{ $0.id == key })?.parent
        }
        return true
    }
}

struct MindIndex {
    struct Path: Hashable, Identifiable {
        let from: UUID, to: UUID, label: String
        var id: Self { self }
    }
    var nodes = [UUID:MindNote]()
    var links = [Path]()
    var incoming = [UUID:[Path]](), outgoing = [UUID:[Path]]()
    var tags = [UUID:[String]]()
    var names = [String:UUID]()
    var ambiguous = Set<String>()
    var missing = [UUID:[String]]()
    private static let refs = try! NSRegularExpression(pattern:#"(!?)\[\[([^\]\n|]+)(?:\|[^\]\n]*)?\]\]|(?<![\p{L}\d_])([@#][\p{L}\d_/-]+)"#)
    init(_ notes: [MindNote]) {
        for note in notes where note.live {
            nodes[note.id] = note
            let key = MindSpace.canonical(note.display)
            if let other = names[key], other != note.id { ambiguous.insert(key) }
            names[key] = note.id
        }
        let titles = Set(names.keys)
        for note in notes where note.live {
            for alias in note.aliases ?? [] {
                let key = MindSpace.canonical(alias)
                if titles.contains(key) { continue }
                if let other = names[key], other != note.id { ambiguous.insert(key) }
                names[key] = note.id
            }
        }
        for key in ambiguous { names[key] = nil }
        var unique = Set<Path>()
        for note in notes where note.live {
            func connect(_ to: UUID, _ label: String) -> Path? {
                guard to != note.id else { return nil }
                let path = Path(from:note.id,to:to,label:label)
                return unique.insert(path).inserted ? path : nil
            }
            var paths = [Path]()
            for arc in note.links where nodes[arc.target] != nil {
                if let path = connect(arc.target,arc.label) { paths.append(path) }
            }
            if let host = note.branchOf, host != note.id, nodes[host] != nil {
                let edge = Path(from:host,to:note.id,label:"Ветка")
                if unique.insert(edge).inserted { links.append(edge); outgoing[host,default:[]].append(edge); incoming[note.id,default:[]].append(edge) }
            }
            if let parent = note.parent, nodes[parent] != nil, let path = connect(parent,"Часть") { paths.append(path) }
            var labels = note.tags.split { $0 == "," || $0.isWhitespace }.map { $0.hasPrefix("#") ? String($0) : "#" + $0 }
            let s = note.text as NSString
            for hit in Self.refs.matches(in:note.text,range:NSRange(location:0,length:s.length)) {
                let wiki = hit.range(at:2).location != NSNotFound
                let token = s.substring(with:hit.range(at:wiki ? 2 : 3))
                if !wiki && token.hasPrefix("#") { labels.append(token); continue }
                let title = wiki ? token : String(token.dropFirst())
                let label = !wiki ? "Упоминание" : hit.range(at:1).length == 1 ? "Вставка" : "Ссылка"
                if let target = names[MindSpace.canonical(title)] {
                    if let path = connect(target,label) { paths.append(path) }
                } else { missing[note.id,default:[]].append(title) }
            }
            tags[note.id] = Set(labels).sorted()
            for path in paths {
                links.append(path)
                incoming[path.to,default:[]].append(path)
                outgoing[path.from,default:[]].append(path)
            }
        }
    }
    func nearby(_ key: UUID, depth: Int) -> Set<UUID> {
        var seen = Set([key]), wave = [key]
        for _ in 0..<max(0,depth) {
            var next = [UUID]()
            for id in wave {
                for edge in (incoming[id] ?? []) + (outgoing[id] ?? []) {
                    let neighbor = edge.from == id ? edge.to : edge.from
                    if seen.insert(neighbor).inserted { next.append(neighbor) }
                }
            }
            wave = next
            if wave.isEmpty { break }
        }
        return seen
    }
    func canBranch(_ child: UUID, under host: UUID) -> Bool {
        guard nodes[host] != nil else { return false }
        var seen = Set([child])
        var next: UUID? = host
        while let key = next {
            guard seen.insert(key).inserted else { return false }
            next = nodes[key]?.branchOf
        }
        return true
    }
    func degree(_ id: UUID) -> Int { (incoming[id]?.count ?? 0) + (outgoing[id]?.count ?? 0) }
}

// All positions live in world space. Only the camera projects them into the viewport.
struct MindCloud {
    struct Point {
        let id: UUID, name: String, tint: Int, degree: Int, fixed: Bool
        var p: SIMD3<Float>
        var host: Int?
        var root = 0
        var angle: Float = 0
        var reach: Float = 0
        var children = 0
    }
    var branches = [Int]()
    var points = [Point]()
    var lines = [SIMD2<Int>]()
    init() {}
    init(_ notes: [MindNote], index: MindIndex, space: MindSpace) {
        var byID = [UUID:Int]()
        for n in notes {
            var seed = UInt64(5381)
            for c in n.id.uuidString.utf8 { seed = (seed &* 33) &+ UInt64(c) }
            func unit() -> Float {
                seed = seed &* 6364136223846793005 &+ 1
                return Float(seed >> 40) / 16777216
            }
            let phi = unit() * 2 * Float.pi
            let z = unit() * 2 - 1
            let radius = sqrt(1 - z*z) * (0.32 + 0.76 * sqrt(unit()))
            let p = SIMD3<Float>(radius*cos(phi),radius*sin(phi),z*0.86)
            byID[n.id] = points.count
            points.append(Point(id:n.id,name:String(n.display.prefix(38)),tint:space.kind(n.kind).tint,
                                degree:index.degree(n.id),fixed:n.pin != nil,p:n.pin ?? (notes.count == 1 ? .zero : p)))
        }
        for edge in index.links {
            if let i = byID[edge.from], let j = byID[edge.to] { lines.append(.init(i,j)) }
        }
        // Only explicit user-made branches become satellites. Project them in
        // parent-first order, independent of creation order or filtered parents.
        var groups = [Int:[Int]]()
        var roots = [Int]()
        for (i,note) in notes.enumerated() {
            points[i].root = i
            if let id = note.branchOf, let j = byID[id], j != i {
                groups[j,default:[]].append(i)
            } else { roots.append(i) }
        }
        var queue = roots, cursor = 0
        while cursor < queue.count {
            let parent = queue[cursor]; cursor += 1
            guard let kids = groups[parent] else { continue }
            let host = points[parent]
            points[parent].children = kids.count
            for (slot,i) in kids.enumerated() {
                let nested = host.host != nil
                let width = nested ? 5 : 10
                let layer = slot/width
                let count = min(width,kids.count-layer*width)
                let fraction = (Float(slot%width)+0.5)/Float(count)
                let angle = nested ? host.angle+(fraction-0.5)*2.34 : fraction*2*Float.pi + Float(layer)*0.45 - 3.95
                points[i].host = parent; points[i].root = host.root
                points[i].angle = angle
                points[i].reach = (nested ? 17 : 22) + Float(layer)*15
                branches.append(i)
                queue.append(i)
            }
        }
        if queue.count != points.count {
            // A malformed imported cycle is displayed as ordinary stand-alone notes.
            let visited = Set(queue)
            roots.append(contentsOf:points.indices.filter { !visited.contains($0) })
        }
        defer {
            for i in branches {
                let root = points[i].root
                let anchor = points[root].p
                points[i].p = anchor
            }
        }
        if roots.count == 1, let root = roots.first, !points[root].fixed { points[root].p = .zero }
        guard space.layout.forces, roots.count > 1 else { return }
        let weight = Float(space.layout.attraction)
        let n = roots.count
        let samples = min(24,n-1)
        // Bounded repulsion samples avoid an all-pairs pass. Never run this in the draw loop.
        for round in 0..<(n < 500 ? 18 : 7) {
            if Task.isCancelled { return }
            var delta = [SIMD3<Float>](repeating:.zero,count:points.count)
            for pair in lines {
                let from = points[pair.x].root, to = points[pair.y].root
                if from == to { continue }
                let d = points[to].p - points[from].p
                let r = max(0.01,sqrt((d*d).sum()))
                let force = d * ((r-0.42)/r * weight * 0.13)
                delta[from] += force; delta[to] -= force
            }
            for (idx,i) in roots.enumerated() where !points[i].fixed {
                let p = points[i].p
                for k in 1...samples {
                    let j = roots[(idx+k+round*samples)%n]
                    let d = p - points[j].p
                    let q = (d*d).sum() + 0.006
                    delta[i] += d * (0.00052/(q*sqrt(q)))
                }
                let v = delta[i]
                let step = max(1,sqrt((v*v).sum())*10)
                points[i].p = p * 0.994 + v / step
            }
        }
    }
}
struct MindCamera {
    var yaw: Float = 0, pitch: Float = 0, zoom: Float = 1
    var focus = SIMD3<Float>.zero
    var shift = SIMD2<Float>.zero
    var a: Float { cos(yaw) }
    var b: Float { sin(yaw) }
    var c: Float { cos(pitch) }
    var d: Float { sin(pitch) }
    func project(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let v = point-focus
        let z = v.z*a - v.x*b
        let scale = zoom * 3 / max(0.45,3 - (v.y*d + z*c))
        return .init((v.x*a + v.z*b)*scale + shift.x,(v.y*c - z*d)*scale + shift.y,scale)
    }
    func move(_ from: SIMD3<Float>, by offset: SIMD2<Float>) -> SIMD3<Float> {
        let xy = offset / project(from).z
        return from + SIMD3<Float>(xy.x*a + xy.y*d*b,xy.y*c,xy.x*b - xy.y*d*a)
    }
}
