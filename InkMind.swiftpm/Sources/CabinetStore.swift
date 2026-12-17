import SwiftUI
import PDFKit
import PencilKit

enum StudioDisk {
    static let root = URL.applicationSupportDirectory.appendingPathComponent("InkMind",isDirectory:true)
    static func folder(_ name:String) -> URL { root.appendingPathComponent(name,isDirectory:true) }
    static func write(_ data:Data,to url:URL) throws {
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:[.atomic,.completeFileProtection])
    }
    static func save<T: Encodable>(_ value:T,to url:URL) throws {
        try write(JSONEncoder().encode(value),to:url)
    }
    static func load<T: Decodable>(_ type:T.Type,from url:URL) throws -> T {
        try JSONDecoder().decode(type,from:Data(contentsOf:url))
    }
    static func asset(_ id:UUID) -> URL { folder("Cards").appendingPathComponent(id.uuidString+".png") }
}
extension WallObject {
    static func book(_ book:Book)->Self { WallObject(caption:book.title,kind:"Книга",bookID:book.id) }
    static func mark(_ mark:Annotation, in book:Book)->Self {
        WallObject(caption:mark.quote,kind:"Цитата",bookID:book.id,section:mark.section,offset:mark.range.location)
    }
    var imageURL: URL? { imageID.map { StudioDisk.asset($0) } }
}

@MainActor final class WallStore:ObservableObject {
    static let shared = WallStore()
    @Published private(set) var boards = [Investigation()]
    @Published var index = 0
    @Published var issue: String?
    private var writable = true
    private let file = StudioDisk.root.appendingPathComponent("walls.json")
    var current:Investigation { boards[index] }
    private init(){ reload() }
    func reload() {
        writable = true
        do {
            let list = FileManager.default.fileExists(atPath:file.path) ? try StudioDisk.load([Investigation].self,from:file) : []
            index = 0; boards = list.isEmpty ? [Investigation()] : list
            if let id = UserDefaults.standard.string(forKey:"activeWall"),
               let n = boards.firstIndex(where:{ $0.id.uuidString == id }) { index = n }
        } catch { writable = false; issue = error.localizedDescription }
    }
    func select(_ i:Int) {
        guard boards.indices.contains(i) else { return }
        index = i; UserDefaults.standard.set(current.id.uuidString,forKey:"activeWall")
    }
    private func persist(_ list:[Investigation]) -> Bool {
        guard writable else { issue = "Архив стен недоступен. Исходные данные сохранены."; return false }
        do { try StudioDisk.save(list,to:file); boards = list; return true }
        catch { issue = error.localizedDescription; return false }
    }
    func create(_ title:String) {
        if persist(boards + [Investigation(title:title)]) { select(boards.count-1) }
    }
    func deleteBoard() {
        var next = boards
        next.remove(at:index)
        if next.isEmpty { next = [Investigation()] }
        select(0)
        if persist(next) { select(0) }
    }
    @discardableResult func update(_ body: (inout Investigation)->Void) -> Bool {
        var next = boards
        body(&next[index])
        return persist(next)
    }
    @discardableResult func put(_ source:WallObject,image:UIImage? = nil,near area:CGRect?=nil)->Bool {
        var object = source
        if let image {
            let id = UUID()
            let size = image.size
            let ratio = min(1,1800/max(1,max(size.width*image.scale,size.height*image.scale)))
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = image.scale*ratio
            let data = UIGraphicsImageRenderer(size:size,format:fmt).pngData { _ in image.draw(at:.zero) }
            do { try StudioDisk.write(data,to:StudioDisk.asset(id)); object.imageID=id }
            catch { issue=error.localizedDescription; return false }
        }
        let locations:[(Double,Double)] = [(0.18,0.31),(0.5,0.38),(0.82,0.31),(0.3,0.78),(0.7,0.77),(0.5,0.75),(0.1,0.71),(0.9,0.74)]
        let n = current.items.count
        let pos = locations[n%locations.count]
        let frame=area ?? CGRect(x:0,y:0,width:1,height:1)
        object.x=WallSpace.position(frame.minX+frame.width*(pos.0+Double(n/8%3)*0.024))
        object.y=WallSpace.position(frame.minY+frame.height*(pos.1-Double(n/8%4)*0.027))
        return update { $0.items.append(object) }
    }
}

@MainActor final class PadStore:ObservableObject {
    static let shared = PadStore()
    @Published private(set) var pads = [PadFile]()
    @Published var issue: String?
    private let folder = StudioDisk.folder("Notebooks")
    private func url(_ id:UUID)->URL { folder.appendingPathComponent(id.uuidString+".json") }
    private init(){ reload() }
    func reload() {
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let urls = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
            var list = [PadFile]()
            for url in urls where url.pathExtension == "json" {
                guard let pad = try? StudioDisk.load(PadFile.self,from:url),
                      pad.id.uuidString == url.deletingPathExtension().lastPathComponent,
                      !pad.pages.isEmpty, pad.pages.allSatisfy({ !$0.layers.isEmpty && ($0.layout?.valid ?? true) }) else {
                    issue = "Один из блокнотов повреждён. Файл сохранён отдельно."; continue
                }
                list.append(pad)
            }
            pads = list.sorted { $0.updated > $1.updated }
        } catch { issue = error.localizedDescription }
    }
    @discardableResult func save(_ pad:PadFile) -> Bool {
        var item = pad
        item.updated = Date()
        do {
            try StudioDisk.save(item,to:url(item.id))
            pads = [item]+pads.filter { $0.id != item.id }
            return true
        } catch { issue = error.localizedDescription; return false }
    }
    func erase(_ pad:PadFile) {
        do { try FileManager.default.removeItem(at:url(pad.id)); pads.removeAll { $0.id == pad.id } }
        catch { issue = error.localizedDescription }
    }
    func insert(_ clip:UIImage,into destination:PadFile?) {
        var pad = destination ?? PadFile(title:"Вырезки",pages:[])
        pad.pages.append(PadPage(picture:clip.pngData()))
        save(pad)
    }
}

struct ConvertPad:View {
    let book:Book
    @Environment(\.dismiss) private var dismiss
    @State private var almost = false
    @State private var error = ""
    @State private var work = false
    @State private var from = 1
    @State private var to = 1
    @AppStorage("paper") private var paper = Paper.paper
    var body:some View {
        VStack(alignment:.leading,spacing:22){
            Text("В блокнот").font(.largeTitle)
            Text(book.title).font(.title2)
            Text("Текст можно редактировать. Для изображений используется распознавание на iPad. Выберите до 50 частей за один раз.").foregroundStyle(.secondary)
            Stepper("Начало · \(from)",value:$from,in:1...max(1,book.count)).onChange(of:from){_,n in to = max(n,min(to,n+49)) }
            Stepper("Конец · \(to)",value:$to,in:from...max(from,min(book.count,from+49)))
            if work { ProgressView() }
            Text(error)
            HStack {
                Button("Закрыть"){dismiss()}
                Spacer()
                Button("Создать"){ convert() }.buttonStyle(.bordered).disabled(work)
            }
        }.padding(30).printed(on:paper).onAppear { to = min(50,book.count) }
    }
    private func convert(){
        work = true
        let range = (from-1)..<to
        Task {
            defer { work = false }
            var pages = [PadPage]()
            let doc = book.isPDF ? PDFDocument(url:book.pdf) : nil
            if doc?.allowsCopying == false { error = "Копирование запрещено в PDF."; return }
            for n in range {
                var text = ""
                if let p = doc?.page(at:n) {
                    text = p.string ?? ""
                    if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        let image = p.thumbnail(of:CGSize(width:1550,height:2100),for:.cropBox)
                        text = await WrittenText.read(image)
                        if text.isEmpty { pages.append(PadPage(picture:image.jpegData(compressionQuality:0.76))) }
                    }
                } else { text = (try? String(contentsOf:book.section(n),encoding:.utf8)) ?? "" }
                for part in ReadingMaterial.chunks(text,limit:1200) { pages.append(PadPage(text:part)) }
            }
            guard !pages.isEmpty else { error = "Нет текста для преобразования."; return }
            if PadStore.shared.save(PadFile(title:book.title,pages:pages)) { dismiss() }
            else { error = PadStore.shared.issue ?? "" }
        }
    }
}
