import Foundation
import CoreGraphics

enum SnapShape {
    static func refine(_ points:[CGPoint]) -> [CGPoint]? {
        guard points.count > 4, let start = points.first,let end = points.last else { return nil }
        let box = points.reduce(CGRect.null) { $0.union(CGRect(origin:$1,size:.zero)) }
        let radius = max(box.width,box.height)
        let gap = hypot(start.x-end.x,start.y-end.y)
        guard radius > 21 else { return nil }
        if gap > radius * 0.8 {
            let dx=end.x-start.x,dy=end.y-start.y
            let deviation = points.map { abs(($0.x-start.x)*dy-($0.y-start.y)*dx)/gap }.max() ?? 0
            guard deviation < max(5,gap * 0.075) else { return nil }
            let target = CGPoint(x:abs(dx)<gap*0.07 ? start.x : end.x,y:abs(dy)<gap*0.07 ? start.y : end.y)
            return (0...32).map { i in
                let t=CGFloat(i)/32
                return CGPoint(x:start.x+(target.x-start.x)*t,y:start.y+(target.y-start.y)*t)
            }
        }
        guard gap < radius*0.30,min(box.width,box.height)>16 else { return nil }
        let coords = points.map { CGPoint(x:2*($0.x-box.midX)/box.width,y:2*($0.y-box.midY)/box.height) }
        let border = coords.filter { max(abs($0.x),abs($0.y)) > 0.87 }
        let corners = Set(coords.filter { min(abs($0.x),abs($0.y))>0.79 }.map { ($0.x>0 ? 1:0)+($0.y>0 ? 2:0) })
        if corners.count == 4 && border.count * 5 >= points.count*4 {
            let a = CGPoint(x:box.minX,y:box.minY), b = CGPoint(x:box.maxX,y:box.maxY)
            let path = [a,CGPoint(x:b.x,y:a.y),b,CGPoint(x:a.x,y:b.y),a]
            var out=[CGPoint]()
            for i in 0..<4 {
                let p = path[i], q = path[i+1]
                for n in 0...12 { let t=CGFloat(n)/12; out.append(CGPoint(x:p.x+(q.x-p.x)*t,y:p.y+(q.y-p.y)*t)) }
            }
            return out
        }
        let err = coords.reduce(CGFloat.zero){ $0+abs(hypot($1.x,$1.y)-1) }/CGFloat(coords.count)
        guard err < 0.17 else { return nil }
        let circle = min(box.width,box.height)>radius*0.76
        let rx = circle ? (box.width+box.height)/4 : box.width/2
        let ry = circle ? rx : box.height/2
        return (0...96).map { i in
            let a = CGFloat.pi*CGFloat(i)/48
            return CGPoint(x:box.midX+cos(a)*rx,y:box.midY+sin(a)*ry)
        }
    }
}

struct HangingMotion {
    var angle: Double = 0
    var speed: Double = 0
    var awake: Bool { angle != 0 || speed != 0 }
    mutating func tick(_ dt:Double, length:Double) {
        let span = max(0,min(0.06,dt))
        let count = max(1,Int(ceil(span*120)))
        let step = span/Double(count)
        for _ in 0..<count {
            speed -= (1850/max(36,length)*sin(angle)+2.1*speed)*step
            angle += speed*step
            if abs(angle)>0.93 { angle = angle > 0 ? 0.93 : -0.93; speed *= -0.26 }
        }
        if abs(angle)<0.001 && abs(speed)<0.007 { angle = 0; speed = 0 }
    }
}

enum LeafStyle: String, CaseIterable, Codable {
    case plain = "Чистая", lined = "В линейку", square = "Клетка", dots = "Точки"
    case cornell = "Конспект", planner = "План дня", meeting = "Встреча", week = "Неделя", music = "Нотная"
}
struct InkLayer: Codable, Identifiable {
    var id = UUID()
    var name = "Чернила"
    var visible = true
    var ink = Data()
}
enum PageElementKind:String, Codable, CaseIterable {
    case title="Заголовок", body="Текст", field="Поле", table="Таблица"
    case tasks="Чек-лист", bullets="Список", numbered="Нумерация", quote="Цитата", line="Разделитель"
    var symbol:String {
        switch self {
        case .title:return "textformat.size"
        case .body:return "text.alignleft"
        case .field:return "rectangle.and.pencil.and.ellipsis"
        case .table:return "tablecells"
        case .tasks:return "checklist"
        case .bullets:return "list.bullet"
        case .numbered:return "list.number"
        case .quote:return "text.quote"
        case .line:return "minus"
        }
    }
    var list:Bool { self == .tasks || self == .bullets || self == .numbered }
}

struct PageElement:Identifiable, Codable, Equatable {
    var id=UUID()
    let kind:PageElementKind
    var cells:[[String]]
    var done=Set<Int>()
    var heading=true
    init(_ kind:PageElementKind) {
        self.kind=kind
        switch kind {
        case .table: cells=Array(repeating:Array(repeating:"",count:3),count:3)
        case .field: cells=[["",""]]
        default: cells=[[""]]
        }
    }
    var width:Int {cells.first?.count ?? 0}
    var valid:Bool {
        guard (1...40).contains(cells.count),(1...8).contains(width),
              cells.allSatisfy({$0.count==width}) else{return false}
        switch kind {
        case .table:return true
        case .field:return width==2 && cells.count==1
        default:return width==1 && (kind.list || cells.count==1)
        }
    }
    mutating func removeRow(_ i:Int) {
        guard cells.count>1,cells.indices.contains(i) else{return}
        cells.remove(at:i)
        done=Set(done.filter{$0 != i}.map{$0>i ? $0-1:$0})
    }
    mutating func addColumn() {
        guard kind == .table,width<8 else{return}
        for n in cells.indices {cells[n].append("")}
    }
    mutating func removeColumn(_ index:Int) {
        guard kind == .table,width>1,(0..<width).contains(index) else{return}
        for n in cells.indices where cells[n].indices.contains(index) {cells[n].remove(at:index)}
    }
    func prefix(_ row:Int)->String {
        switch kind {
        case .tasks:return done.contains(row) ? "☑  ":"☐  "
        case .bullets:return "•  "
        case .numbered:return "\(row+1).  "
        default:return ""
        }
    }
    var text:String {
        if kind == .line {return "────────"}
        return cells.enumerated().map { n,row in
            prefix(n)+row.joined(separator:kind == .field ? " — ":"\t")
        }.joined(separator:"\n")
    }
}

struct PageLayout:Codable,Equatable {
    var margin=36.0
    var ruled=false
    var elements=[PageElement]()
    var valid:Bool {
        (18...95).contains(margin) && elements.count<=100 && elements.allSatisfy(\.valid) &&
        Set(elements.map(\.id)).count == elements.count
    }
    var emptyCopy:PageLayout {PageLayout(margin:margin,ruled:ruled)}
}

struct PadPage: Codable, Identifiable {
    var id = UUID()
    var style: LeafStyle = .plain
    var text = ""
    var recognition = ""
    var layers = [InkLayer()]
    var picture: Data?
    var checked = false
    var showText = true
    var showPicture = true
    var landscape: Bool?
    var layout:PageLayout?
    var searchableText:String {
        let extra=layout?.elements.map(\.text) ?? []
        return ([text]+extra+[recognition]).filter{!$0.isEmpty}.joined(separator:"\n")
    }
    var sheetBounds: CGRect {
        landscape == true ? CGRect(x: 0, y: 0, width: 960, height: 704) : CGRect(x: 0, y: 0, width: 704, height: 960)
    }
}
struct PadFile: Codable, Identifiable {
    var id = UUID()
    var title = "Блокнот"
    var pages = [PadPage()]
    var tool = "Ручка"
    var thickness = 3.0
    var opacity = 0.9
    var color = 0x312922
    var updated = Date()
    var source: UUID?
    var section: Int?
    var anchor: Int?
    var tags = ""
    var favorite = false
    var coverFinish:Int?
    var coverSeal:String?
    var elastic:Bool?
    var group:String?
    var priority:Int?
    var groupName:String { (group ?? "").trimmingCharacters(in:.whitespacesAndNewlines) }
    var grade:Int { min(2,max(0,priority ?? 0)) }
    var bodyText: String {
        pages.map(\.searchableText).joined(separator:"\n\n")
    }
    func follows(_ address: PageAddress, pdf: Bool) -> Bool {
        guard section == address.section, let anchor else { return false }
        return pdf || NSLocationInRange(anchor,address.range)
    }
}

enum PadOrder:String,CaseIterable {
    case recent="По изменению",priority="По приоритету",title="По названию",pages="По числу страниц",group="По группам"
    func ordered(_ pads:[PadFile])->[PadFile] {
        pads.sorted { a,b in
            switch self {
            case .priority: if a.grade != b.grade {return a.grade>b.grade}
            case .group: if a.groupName != b.groupName {return a.groupName.localizedStandardCompare(b.groupName) == .orderedAscending}
            case .title: if a.title != b.title {return a.title.localizedStandardCompare(b.title) == .orderedAscending}
            case .pages: if a.pages.count != b.pages.count {return a.pages.count>b.pages.count}
            case .recent: if a.favorite != b.favorite {return a.favorite}
            }
            return a.updated>b.updated
        }
    }
}

struct WallObject: Identifiable,Codable {
    var id = UUID()
    var caption: String
    var kind = "Мысль"
    var stickerColor:Int?
    var bookID: UUID?
    var section: Int?
    var offset = 0
    var imageID: UUID?
    var x = 0.5
    var y = 0.5
    var length = 0.10
    var size = 1.0
}
// The original 0...1 coordinates occupy the middle of the larger wall.
enum WallSpace {
    static let minimum:CGFloat=0.1
    static let maximum:CGFloat=3.2
    static let half:CGFloat=5
    static func clamp(_ value:CGFloat)->CGFloat {min(maximum,max(minimum,value))}
    static func position(_ n:Double)->Double {max(-4.2,min(5.2,n))}
    static func pan(_ proposed:CGFloat,dimension:CGFloat,zoom:CGFloat)->CGFloat {
        let start=dimension*(1-(half+0.5)*zoom)
        let end=dimension*(half-0.5)*zoom
        return min(end,max(start,proposed))
    }
    static func fit(_ region:CGRect,in size:CGSize)->CGFloat {
        guard size.width>0,size.height>0,!region.isNull else{return 1}
        return min(1,clamp(min(size.width/max(1,region.width),size.height/max(1,region.height))*0.92))
    }
}

struct ThreadLink: Identifiable,Codable {
    var id = UUID()
    var from: UUID
    var to: UUID
    var category = 0
    var note = ""
    func connects(_ a: UUID,_ b: UUID) -> Bool { (from==a && to==b) || (from==b && to==a) }
}
struct Investigation: Identifiable,Codable {
    var id = UUID()
    var title = "Кабинет"
    var items = [WallObject]()
    var threads = [ThreadLink]()
    mutating func remove(_ id:UUID) {
        items.removeAll { $0.id == id }
        threads.removeAll { $0.from == id || $0.to == id }
    }
}

// Saved styles use raw names so older installations can read the remaining values.
struct PagePreset:Codable,Equatable,Identifiable {
    var name:String
    var face:String
    var size:Double
    var spacing:Double
    var margin:Double
    var spread:Bool
    var paper:String?
    var ink:String?
    var shade:Double?
    var warmth:Double?
    var tracking:Double?
    var id:String {name}
    static func gap(size:Double,ratio:Double,natural:Double)->Double {
        min(16,max(0,((size*ratio-natural)*2).rounded()/2))
    }
    func matches(_ current:PagePreset)->Bool {
        face==current.face && size==current.size && spacing==current.spacing &&
        (tracking ?? 0)==(current.tracking ?? 0) && margin==current.margin && (paper==nil || spread==current.spread) &&
        (paper==nil || (paper==current.paper && ink==current.ink && shade==current.shade && warmth==current.warmth))
    }
    static func index(_ name:String,in list:[PagePreset])->Int? {
        list.firstIndex{$0.name.localizedCaseInsensitiveCompare(name) == .orderedSame}
    }
}
