import SwiftUI

struct MindDestinationMenu: View {
    let space: MindSpace
    let current: UUID?
    let move: (UUID?) -> Void

    var body: some View {
        Menu {
            Button(space.name,systemImage:current == nil ? "checkmark" : "house") { move(nil) }
            ForEach(space.directories.sorted { space.folderName($0.id).localizedStandardCompare(space.folderName($1.id)) == .orderedAscending }) { folder in
                Button(space.folderName(folder.id),systemImage:current == folder.id ? "checkmark" : "folder") { move(folder.id) }
            }
        } label: { Label("Переместить в папку",systemImage:"folder") }
    }
}

struct MindTree: View {
    @ObservedObject var store: MindStore
    let selected: UUID?
    let open: (MindNote) -> Void
    let create: (UUID?) -> Void
    @State private var collapsed = Set<UUID>()
    @State private var initialized = false
    @State private var location: UUID?
    @State private var pending: MindDirectory?
    @State private var removal: MindDirectory?
    @State private var name = ""
    @State private var search = ""
    @State private var mode = 0
    @State private var order = 0
    private var space: MindSpace { store.space }
    private var fg: Color { space.layout.textColor }
    private var current: MindNote? { selected.flatMap { store.index.nodes[$0] } }
    private struct Row: Identifiable {
        let id: UUID
        let depth: Int
        var folder: MindDirectory?
        var note: MindNote?
    }
    private var rows: [Row] {
        let dirs = space.directories.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let folders = Dictionary(grouping:dirs,by:\.parent)
        let set = Set(dirs.map(\.id))
        let notes = space.notes.filter {
            $0.live && (mode != 2 || $0.favorite) && (mode != 1 || $0.matches(search) || space.folderName($0.folderID).localizedCaseInsensitiveContains(search))
        }.sorted { a,b in
            if order == 2 { return a.modified > b.modified }
            let cmp = a.display.localizedStandardCompare(b.display)
            return order == 0 ? cmp == .orderedAscending : cmp == .orderedDescending
        }
        if mode != 0 { return notes.map { Row(id:$0.id,depth:0,note:$0) } }
        let groups = Dictionary(grouping:notes) { n in n.folderID.flatMap { set.contains($0) ? $0 : nil } }
        var result = [Row](), visited = Set<UUID>()
        func append(_ parent: UUID?, _ depth: Int) {
            for folder in folders[parent] ?? [] where visited.insert(folder.id).inserted {
                result.append(Row(id:folder.id,depth:depth,folder:folder))
                if !collapsed.contains(folder.id) { append(folder.id,depth+1) }
            }
            for n in groups[parent] ?? [] { result.append(Row(id:n.id,depth:depth,note:n)) }
        }
        append(nil,0)
        return result
    }
    private func reveal(_ folder: UUID?) {
        location = folder
        collapsed.subtract(space.path(to:folder).map(\.id))
    }
    private func prompt(_ folder: MindDirectory) {
        name = folder.name
        pending = folder
    }
    private func apply(_ dir: MindDirectory) {
        var next = space
        guard next.setFolder(dir) else {
            store.issue = "Проверь название и путь. В одной папке названия должны различаться. Символы / и \\ недоступны."
            return
        }
        if store.change(reindex:false,{ $0.folders = next.folders }) { reveal(dir.id); mode = 0 }
    }
    private func relocate(_ id: UUID, _ folder: UUID?) -> Bool {
        guard store.flushEditor(), var note = store.index.nodes[id] else { return false }
        note.folderID = folder
        if store.put(note) { reveal(folder); return true }
        return false
    }
    private func drop(_ values: [String], in folder: UUID?) -> Bool {
        guard let value = values.first, value.hasPrefix("inkmind-note:"), let id = UUID(uuidString:String(value.dropFirst(13))) else { return false }
        return relocate(id,folder)
    }
    private func modeButton(_ number: Int, _ symbol: String, _ label: String) -> some View {
        Button { mode = number } label: {
            Image(systemName:symbol).frame(width:38,height:34)
                .background(fg.opacity(mode == number ? 0.095 : 0),in:RoundedRectangle(cornerRadius:7))
                .opacity(mode == number ? 1 : 0.65)
        }.accessibilityLabel(label)
    }
    private var tools: some View {
        HStack(spacing:4) {
            modeButton(0,"folder","Папки")
            modeButton(1,"magnifyingglass","Поиск")
            modeButton(2,"bookmark","Избранное")
            Spacer()
            Menu {
                Picker("Сортировка",selection:$order) {
                    Text("По названию").tag(0)
                    Text("В обратном порядке").tag(1)
                    Text("Сначала недавние").tag(2)
                }
                Button("Свернуть все",systemImage:"chevron.up.2") { collapsed = Set(space.directories.map(\.id)); location = nil }
                Button("Развернуть все",systemImage:"chevron.down.2") { collapsed = [] }
            } label: { Image(systemName:"arrow.up.arrow.down").frame(width:34,height:34) }.accessibilityLabel("Порядок записей")
        }.padding(.horizontal,9).frame(height:44)
    }
    private var createBar: some View {
        HStack(spacing:0) {
            Button { location = nil; mode = 0 } label: {
                Label(space.name,systemImage:"house").font(.subheadline.weight(.medium)).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
            }.dropDestination(for:String.self) { values,_ in drop(values,in:nil) }
            Button { create(location) } label: { Image(systemName:"square.and.pencil").frame(width:34,height:38) }.accessibilityLabel("Новая заметка")
            Button { prompt(MindDirectory(name:"",parent:location)) } label: {
                Image(systemName:"folder.badge.plus").frame(width:34,height:38)
            }.accessibilityLabel("Создать папку")
        }.padding(.horizontal,12)
    }
    private func directory(_ folder: MindDirectory) -> some View {
        Button {
            location = folder.id
            if !collapsed.insert(folder.id).inserted { collapsed.remove(folder.id) }
        } label: {
            HStack(spacing:7) {
                Image(systemName:collapsed.contains(folder.id) ? "chevron.right" : "chevron.down").font(.system(size:10,weight:.medium)).frame(width:10)
                Image(systemName:"folder").font(.system(size:14))
                Text(folder.name).fontWeight(.medium).lineLimit(1)
                Spacer(minLength:0)
            }.frame(height:35).contentShape(Rectangle())
        }
        .dropDestination(for:String.self) { values,_ in drop(values,in:folder.id) }
        .contextMenu {
            Button("Новая заметка",systemImage:"square.and.pencil") { create(folder.id) }
            Button("Вложенная папка",systemImage:"folder.badge.plus") { prompt(MindDirectory(name:"",parent:folder.id)) }
            Button("Переименовать",systemImage:"pencil") { prompt(folder) }
            MindDestinationMenu(space:space,current:folder.parent) { id in var updated = folder; updated.parent = id; apply(updated) }
            Button("Убрать папку",systemImage:"trash",role:.destructive) { removal = folder }
        }
    }
    private func document(_ item: MindNote) -> some View {
        Button { open(item) } label: {
            HStack(spacing:8) {
                Image(systemName:item.favorite ? "bookmark.fill" : "doc.text").font(.system(size:13)).opacity(0.65)
                VStack(alignment:.leading,spacing:2) {
                    Text(item.display).lineLimit(1)
                    if mode != 0 { Text(space.folderName(item.folderID)).font(.caption2).opacity(0.65).lineLimit(1).truncationMode(.head) }
                }
                Spacer(minLength:0)
            }.padding(.leading,4).frame(minHeight:33).contentShape(Rectangle())
        }
        .draggable("inkmind-note:"+item.id.uuidString)
        .contextMenu {
            Button("Открыть",systemImage:"doc.text") { open(item) }
            MindDestinationMenu(space:space,current:item.folderID) { id in _ = relocate(item.id,id) }
            Button(item.favorite ? "Убрать из избранного" : "В избранное",systemImage:"bookmark") {
                if store.flushEditor(), var latest = store.index.nodes[item.id] { latest.favorite.toggle(); store.put(latest) }
            }
        }
    }
    private var tree: some View {
        let entries = rows
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:1) {
                    ForEach(entries) { row in
                        Group {
                            if let folder = row.folder { directory(folder) }
                            else if let item = row.note { document(item) }
                        }.padding(.leading,9 + CGFloat(min(row.depth,6))*13).padding(.trailing,6)
                            .background(fg.opacity(row.note != nil && selected == row.id ? 0.12 : (row.folder != nil && location == row.id ? 0.052 : 0)),in:RoundedRectangle(cornerRadius:6))
                            .id(row.id)
                    }
                    if entries.isEmpty {
                        Text(mode == 2 ? "Нет избранных записей" : mode == 1 ? "Ничего не найдено" : "Здесь появятся твои записи.")
                            .font(.footnote).opacity(0.6).padding(10)
                    }
                }.padding(.horizontal,6).padding(.vertical,4)
            }
            .onChange(of:selected,initial:true) { _,id in
                if !initialized {
                    if space.notes.count > 25 { collapsed = Set(space.directories.map(\.id)) }
                    initialized = true
                }
                guard let id else { return }
                reveal(current?.folderID)
                DispatchQueue.main.async { reader.scrollTo(id) }
            }
            .onChange(of:current?.folderID) { _,id in reveal(id) }
        }
    }
    var body: some View {
        VStack(spacing:0) {
            tools
            Divider()
            createBar
            if mode == 1 {
                TextField("Найти в Разуме",text:$search).textFieldStyle(.roundedBorder).padding(.horizontal,10).padding(.bottom,5)
            }
            tree
            Divider()
            Text(space.folderName(location)).font(.caption).opacity(0.7).lineLimit(1).truncationMode(.head)
                .frame(maxWidth:.infinity,alignment:.leading).padding(12)
        }.font(.system(size:14)).buttonStyle(.plain)
        .background(fg.opacity(0.045)).background(space.layout.surface)
        .alert("Папка",isPresented:Binding(get:{ pending != nil },set:{ if !$0 { pending = nil } }),presenting:pending) { folder in
            TextField("Название папки",text:$name)
            Button("Сохранить") { var entry = folder; entry.name = name; apply(entry) }
            Button("Отмена",role:.cancel) {}
        } message: { folder in Text(space.folderName(folder.parent)) }
        .confirmationDialog("Убрать папку? Все записи и вложенные папки перейдут на уровень выше.",isPresented:Binding(get:{removal != nil},set:{if !$0 { removal = nil }}),titleVisibility:.visible,presenting:removal) { folder in
            Button("Убрать папку",role:.destructive) {
                if store.flushEditor(), store.change({ $0.dissolveFolder(folder.id) }) { reveal(folder.parent) }
            }
        }
    }
}
