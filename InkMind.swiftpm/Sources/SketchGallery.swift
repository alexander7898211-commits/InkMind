import SwiftUI
import PencilKit

struct SketchItem: Codable, Identifiable {
    var id = UUID()
    var title = ""
    var modified = Date()
    var file = UUID()
    var url: URL { SketchStore.folder.appendingPathComponent(file.uuidString + ".drawing") }
}

// Drawings are kept apart from the index. Commit a new drawing and index
// before retiring the previous copy, including when a write is interrupted.
@MainActor final class SketchStore: ObservableObject {
    static let shared = SketchStore()
    nonisolated static let folder = URL.applicationSupportDirectory.appendingPathComponent("InkMind/Sketches")
    @Published private(set) var list = [SketchItem]()
    @Published var warning: String?
    private var writable = true
    private var index: URL { Self.folder.appendingPathComponent("index.json") }

    private init(){ reload() }
    func reload() {
        do {
            try FileManager.default.createDirectory(at:Self.folder,withIntermediateDirectories:true)
            if FileManager.default.fileExists(atPath:index.path) {
                list = try JSONDecoder().decode([SketchItem].self,from:Data(contentsOf:index))
            }
        } catch { writable = false; warning = "Не удалось открыть список скетчей. Файлы остались на iPad." }
    }
    private func persist(_ next: [SketchItem]) throws {
        if !writable { throw CocoaError(.fileWriteNoPermission) }
        try JSONEncoder().encode(next).write(to:index,options:[.atomic,.completeFileProtection])
        list = next
    }

    func save(_ item: SketchItem, drawing: Data) throws {
        var next = item
        next.modified = Date()
        next.file = UUID()
        let old = list.first { $0.id == item.id }
        try drawing.write(to:next.url,options:[.atomic,.completeFileProtection])
        do { try persist([next] + list.filter { $0.id != item.id }) }
        catch { try? FileManager.default.removeItem(at:next.url); throw error }
        if let old { try? FileManager.default.removeItem(at:old.url) }
    }
    func remove(_ item: SketchItem) {
        do {
            try persist(list.filter { $0.id != item.id })
            try FileManager.default.removeItem(at:item.url)
        } catch { warning = error.localizedDescription }
    }
}

enum SketchRenderer {
    static func image(_ drawing: PKDrawing, limit: CGFloat, paper: Bool) -> UIImage? {
        guard !drawing.bounds.isEmpty else { return nil }
        let area = drawing.bounds.insetBy(dx:-18,dy:-18)
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(3, limit / max(area.width,area.height))
        format.opaque = paper
        return UIGraphicsImageRenderer(size:area.size,format:format).image { context in
            if paper {
                UIColor.white.setFill()
                context.fill(CGRect(origin:.zero,size:area.size))
            }
            UITraitCollection(userInterfaceStyle:.light).performAsCurrent {
                drawing.image(from:area,scale:format.scale).draw(at:.zero)
            }
        }
    }
}

struct SketchImage: View {
    let url: URL
    @State private var image: UIImage?
    @State private var failed = false
    var body: some View {
        ZStack {
            Color.white
            if let image { Image(uiImage:image).resizable().scaledToFit().padding(6) }
            else if failed { Image(systemName:"exclamationmark.triangle").foregroundStyle(.gray) }
            else { ProgressView() }
        }.clipShape(RoundedRectangle(cornerRadius:7)).task(id:url) {
            failed = false
            let source = url
            let picture = await Task.detached(priority:.utility) { () -> UIImage? in
                guard let data = try? Data(contentsOf:source), let drawing = try? PKDrawing(data:data) else { return nil }
                return SketchRenderer.image(drawing,limit:490,paper:true)
            }.value
            if !Task.isCancelled { image = picture; failed = picture == nil }
        }
    }
}

private struct SketchDraft: Identifiable {
    let item: SketchItem
    var data: Data?
    var id: UUID { item.id }
}

struct SketchGallery: View {
    var onPick: ((Data) -> Void)? = nil
    @ObservedObject private var store = SketchStore.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @State private var search=""
    @State private var recent=true
    @AppStorage("galleryLarge") private var large=false
    private var pieces:[SketchItem] {
        store.list.filter{ search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
            .sorted { recent ? $0.modified > $1.modified : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    @State private var draft: SketchDraft?
    @State private var deleting: SketchItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let warning = store.warning { Text(warning).font(.footnote).padding() }
                if onPick != nil {
                    Text("Выберите рисунок. На страницу попадёт его отдельная копия.")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal)
                }
                if store.list.isEmpty {
                    ContentUnavailableView {
                        Label("Альбом пуст", systemImage:"paintbrush.pointed")
                    } description: {
                        Text("Скетчи можно добавить в книгу или календарь, сохранить в «Фото» и экспортировать в PNG.")
                    } actions: {
                        Button("Создать скетч") { create() }.buttonStyle(.bordered)
                    }.padding(.top,84)
                } else {
                    HStack(spacing:14) {
                        Text("АЛЬБОМ   ·   \(pieces.count)").font(.caption.bold()).tracking(1.7)
                        Spacer()
                        Picker("Порядок",selection:$recent) {
                            Text("Недавние").tag(true);Text("По имени").tag(false)
                        }.pickerStyle(.segmented).frame(maxWidth:240)
                        Button {large.toggle()} label:{Image(systemName:large ? "square.grid.3x3":"square.grid.2x2")}
                            .accessibilityLabel("Масштаб скетчей")
                    }.padding(.horizontal,24)
                    if pieces.isEmpty {ContentUnavailableView.search(text:search)}
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:large ? 292:178,maximum:large ? 490:314),spacing:24)],spacing:27) {
                        ForEach(pieces) { item in card(item) }
                    }.padding(24)
                }
            }.background(PaperStock(paper:paper).ignoresSafeArea())
                .navigationTitle("Скетчи").searchable(text:$search,prompt:"Название рисунка")
                .toolbar {
                    if onPick != nil {
                        ToolbarItem(placement:.cancellationAction) { Button("Назад") { dismiss() } }
                    }
                    ToolbarItem(placement:.primaryAction) {
                        Button { create() } label: { Label("Новый скетч",systemImage:"plus") }
                    }
                }
        }.printed(on:paper,shade:shade)
        .fullScreenCover(item:$draft) { item in
            SketchStudio(item:item.item, data:item.data)
        }
        .confirmationDialog("Удалить скетч из альбома?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),
                            titleVisibility:.visible,presenting:deleting) { item in
            Button("Удалить",role:.destructive) { store.remove(item) }
            Button("Отмена",role:.cancel) {}
        } message: { _ in Text("Копии в книгах и календаре сохранятся.") }
    }

    private func create() { draft = SketchDraft(item:SketchItem(title:"Скетч \(store.list.count + 1)")) }

    private func open(_ item: SketchItem) {
        guard let data = try? Data(contentsOf:item.url), (try? PKDrawing(data:data)) != nil else {
            store.warning = "Рисунок не удалось прочитать. Оригинал сохранён."
            return
        }
        if let onPick { onPick(data); dismiss() }
        else { draft = SketchDraft(item:item,data:data) }
    }

    private func card(_ item: SketchItem) -> some View {
        VStack(alignment:.leading,spacing:9) {
            Button { open(item) } label: {
                SketchImage(url:item.url).aspectRatio(1.18,contentMode:.fit)
                    .padding(11).background(.white)
                    .overlay(Rectangle().inset(by:6).stroke(.black.opacity(0.15),lineWidth:0.6))
                    .background(Color(white:0.84).offset(x:2,y:3))
                    .shadow(color:.black.opacity(0.14),radius:6,y:5)
                    .overlay(alignment:.top) {
                        Rectangle().fill(Color(red:0.84,green:0.78,blue:0.64).opacity(0.64))
                            .frame(width:58,height:16).rotationEffect(.degrees(-3)).offset(y:-6)
                    }
            }.accessibilityLabel(item.title).buttonStyle(.plain)
            HStack {
                Button { open(item) } label: {
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.title).font(.system(.headline,design:.serif)).lineLimit(1)
                        Text(item.modified,format:.dateTime.day().month(.abbreviated).year()).font(.caption).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
                Spacer()
                if onPick == nil {
                    Menu {
                        Button("Открыть и экспортировать") { open(item) }
                        Button("Удалить",role:.destructive) { deleting = item }
                    } label: { Image(systemName:"ellipsis").frame(width:38,height:38) }
                }
            }
        }
    }
}
