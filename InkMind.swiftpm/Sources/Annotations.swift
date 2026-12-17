import SwiftUI
import PencilKit

enum MarkTool: String, Codable, CaseIterable {
    case pencil = "Карандаш", pen = "Ручка", highlight = "Маркер"
    case underline = "Подчеркнуть", note = "Заметка", erase = "Ластик"
    case capture = "Вырезка"
    case sticker = "Стикер", favorite = "Избранное"
    static let tools: [MarkTool] = [.pencil, .pen, .highlight, .underline, .note, .sticker, .capture, .erase]
    var symbol: String {
        switch self {
        case .pencil: return "pencil"
        case .pen: return "pencil.tip"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .note: return "note.text"
        case .erase: return "eraser"
        case .capture: return "scissors"
        case .sticker: return "scribble.variable"
        case .favorite: return "heart.fill"
        }
    }
    var freehand: Bool { self == .pencil || self == .pen }
}

enum Pigment: String, CaseIterable, Codable {
    case graphite = "Графит", indigo = "Индиго", ochre = "Охра", sage = "Шалфей"
    func color(_ night: Bool) -> UIColor {
        if InkMode.active {return .black}
        switch self {
        case .graphite: return night ? Paper.night.ink : Paper.paper.ink
        case .indigo: return night ? UIColor(red: 0.6, green: 0.76, blue: 1, alpha: 1)
            : UIColor(red: 0.16, green: 0.29, blue: 0.5, alpha: 1)
        case .sage: return night ? UIColor(red: 0.62, green: 0.83, blue: 0.62, alpha: 1)
            : UIColor(red: 0.18, green: 0.45, blue: 0.32, alpha: 1)
        case .ochre: return night ? UIColor(red: 1, green: 0.76, blue: 0.46, alpha: 1)
            : UIColor(red: 0.68, green: 0.32, blue: 0.08, alpha: 1)
        }
    }
}

struct Annotation: Identifiable, Codable, Equatable {
    var id = UUID()
    let section: Int
    var range: NSRange
    var quote: String
    let tool: MarkTool
    var pigment: Pigment
    var points = [CGPoint]()
    var comment = ""
    var sticker: Data?
    var bookmark: Bool?
    var date: Date?
    var strokeWidth: Double?
    var cuts: [InkCut]?
    var stickerScale:Double?
    var stickerAngle:Double?
    var bookmarkTitle:String?
    var bookmarkKind:String?
    var bookmarkName:String {
        let name = (bookmarkTitle ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        if !name.isEmpty { return name }
        if !comment.isEmpty { return String(comment.prefix(60)) }
        return String(quote.prefix(50))
    }
    var isQuotation: Bool {
        [.favorite,.highlight,.underline,.note].contains(tool) && bookmark != true && range.length > 0 && !quote.isEmpty
    }
}

@MainActor
final class Marks: ObservableObject {
    @Published private(set) var items = [Annotation]()
    @Published var error: String?
    private let file: URL
    private var writable = true
    private var history = [[Annotation]]()
    var canUndo: Bool { !history.isEmpty }

    init(_ book: Book) {
        file = book.folder.appendingPathComponent("margins.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { items = try JSONDecoder().decode([Annotation].self, from: Data(contentsOf: file)) }
        catch { writable = false; self.error = "Не удалось прочитать пометки. Файл сохранён." }
    }
    func save(_ mark: Annotation, delete: Bool = false) {
        guard writable else { error = "Не удалось открыть файл пометок."; return }
        var copy = items.filter { $0.id != mark.id }
        if !delete { copy.append(mark) }
        commit(copy)
    }

    func trim(_ changes: [Annotation]) {
        guard writable, !changes.isEmpty else { return }
        var updates = [UUID: Annotation]()
        for item in changes { updates[item.id] = item }
        commit(items.map { updates[$0.id] ?? $0 })
    }

    private func commit(_ copy: [Annotation]) {
        guard copy != items else { return }
        if write(copy) {
            history.append(items)
            if history.count > 30 { history.removeFirst() }
            items = copy
        }
    }

    private func write(_ value: [Annotation]) -> Bool {
        do {
            try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtection])
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func undo() {
        guard let last = history.last, write(last) else { return }
        history.removeLast()
        items = last
    }

    func removeBoard(_ ids: [UUID]) {
        let cleaned = items.filter { !ids.contains($0.id) }
        guard writable, write(cleaned) else { return }
        history = history.map { snapshot in snapshot.filter { !ids.contains($0.id) } }
        while history.last == cleaned { history.removeLast() }
        items = cleaned
    }
}

struct MarkEditor: View {
    @State var mark: Annotation
    let save: (Annotation) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @State private var handwriting = false
    @FocusState private var writing: Bool
    @FocusState private var naming:Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button("Отмена") { dismiss() }
                Spacer()
                Button("Сохранить") { save(mark); dismiss() }.bold()
            }
            Text("«\(mark.quote)»").font(.system(.title3, design: .serif)).lineLimit(4)
            Hairline()
            Button{writing=false;handwriting=true}label:{Label("Написать от руки",systemImage:"pencil.and.scribble")}
                .sheet(isPresented:$handwriting){WriteText(context:PenContext(preceding:mark.comment,nearby:mark.quote)){ text in mark.comment += (mark.comment.isEmpty ? "" : " ") + text }}
            if mark.bookmark == true {
                TextField("Название закладки",text:Binding(get:{mark.bookmarkTitle ?? ""},set:{mark.bookmarkTitle=$0}))
                    .textFieldStyle(.roundedBorder).focused($naming)
                Picker("Цель",selection:Binding(get:{mark.bookmarkKind ?? "Вернуться"},set:{mark.bookmarkKind=$0})) {
                    ForEach(["Вернуться","Важное","Вопрос","Цитата"],id:\.self){ Text($0) }
                }.pickerStyle(.segmented)
                if !InkMode.active {
                Picker("Цвет ленты", selection: $mark.pigment) {
                    ForEach(Pigment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                }
                Text("Заметка").font(.caption.bold())
            }
            TextEditor(text: $mark.comment).scrollContentBackground(.hidden).focused($writing)
                .font(.system(.body, design: .serif)).accessibilityLabel("Текст заметки")
                .padding(8).background(paper.print.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
        }.padding(24).printed(on: paper).onAppear { if mark.bookmark == true { naming=true } else { writing=true } }
            .presentationDetents([.large])
    }
}

/// A broad chisel nib. The translucent fringes overlap gradually and retain
/// small variations along a pass instead of rounding off each individual word.
enum MarkerPaint {
    static func bands(_ points: [CGPoint], thickness: CGFloat) -> [UIBezierPath] {
        guard points.count > 1 else { return [] }
        let a = points.first!, b = points.last!
        let vertical = abs(b.y-a.y) > abs(b.x-a.x)
        var strips = [UIBezierPath]()
        for band in 0..<7 {
            let path = UIBezierPath()
            let shift = CGFloat(band - 3) * thickness * 0.125
            let lag = sin(CGFloat(band) * 2.4) * 1.6
            path.lineWidth = thickness * (band == 0 || band == 6 ? 0.22 : 0.315)
            path.lineCapStyle = .butt
            path.lineJoinStyle = .round
            for (i,p) in points.enumerated() {
                let t = (vertical ? p.y : p.x) * 0.068
                let wobble = 0.84 * sin(t + CGFloat(band) * 0.47) + 0.4 * cos(2.2 * t)
                let dx = vertical ? shift + wobble : -0.23 * shift + lag
                let dy = vertical ? -0.23 * shift + lag : shift + wobble
                let v = CGPoint(x: p.x + dx, y: p.y + dy)
                if i == 0 { path.move(to: v) } else { path.addLine(to: v) }
            }
            strips.append(path)
        }
        return strips
    }

    static func paint(_ paths: [UIBezierPath], color: UIColor) {
        for (i, path) in paths.enumerated() {
            let opacity: CGFloat = [0.07, 0.13, 0.17, 0.19, 0.17, 0.13, 0.07][i % 7]
            color.withAlphaComponent(opacity).setStroke()
            path.stroke()
        }
    }
}

final class Marginalia: UIView {
    private struct Shape {
        let mark: Annotation
        let hit: UIBezierPath
        let color: UIColor
        var transform: CGAffineTransform?
        var masks = [CGPath]()
        var strips: [UIBezierPath] = []
        var picture: UIImage?
        var box: CGRect?
    }
    var preview:(id:UUID,center:CGPoint,scale:Double,angle:Double)? { didSet { setNeedsDisplay() } }
    func sticker(at point:CGPoint)->(Annotation,CGPoint)? {
        for shape in drawings.reversed() where shape.mark.tool == .sticker {
            guard let box=shape.box else {continue}
            let center=CGPoint(x:box.midX,y:box.midY)
            let local=CGPoint(x:point.x-center.x,y:point.y-center.y)
                .applying(CGAffineTransform(rotationAngle:-(shape.mark.stickerAngle ?? 0)))
            if abs(local.x)<=max(20,box.width/2+6) && abs(local.y)<=max(20,box.height/2+6) {return (shape.mark,center)}
        }
        return nil
    }
    var choosing = false {didSet {if oldValue != choosing {setNeedsDisplay()}}}
    private var drawings = [Shape]()
    var liveCut: CGPath? { didSet { setNeedsDisplay() } }

    func trimmed(by points: [CGPoint]) -> [Annotation] {
        let area = InkCut.outline(points)
        return drawings.compactMap { shape in
            guard let transform = shape.transform else { return nil }
            let stroke = shape.hit.cgPath.copy(strokingWithWidth: shape.hit.lineWidth,
                                              lineCap: .round, lineJoin: .round, miterLimit: 2)
            guard area.boundingBoxOfPath.intersects(stroke.boundingBoxOfPath),
                  area.intersects(stroke) else { return nil }
            var item = shape.mark
            let cut = InkCut(screen: points, transform: transform)
            item.cuts = (item.cuts ?? []) + [cut]
            return item
        }
    }
    private var cache = [UUID: (Data, UIImage)]()

    func render(_ marks: [Annotation], boxes: [WordBox], night: Bool, pdfPoint: ((CGPoint) -> CGPoint)?) {
        drawings = []
        let ids = Set(marks.map(\.id))
        cache = cache.filter { ids.contains($0.key) }
        for mark in marks {
            let words = boxes.filter { NSIntersectionRange($0.range, mark.range).length > 0 }
            let anchor = words.first?.rect
            let path = UIBezierPath()
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            var shape = Shape(mark: mark, hit: path, color: mark.pigment.color(night))
            if mark.tool.freehand || mark.tool == .highlight || mark.tool == .underline {
                if let pdfPoint {
                    let p = pdfPoint(.zero)
                    let x = pdfPoint(CGPoint(x: 1, y: 0))
                    let y = pdfPoint(CGPoint(x: 0, y: 1))
                    shape.transform = CGAffineTransform(a: x.x-p.x, b: x.y-p.y, c: y.x-p.x,
                                                        d: y.y-p.y, tx: p.x, ty: p.y)
                } else if let anchor, anchor.height > 0 {
                    shape.transform = CGAffineTransform(a: anchor.height, b: 0, c: 0, d: anchor.height,
                                                        tx: anchor.minX, ty: anchor.minY)
                }
                if let transform = shape.transform {
                    shape.masks = (mark.cuts ?? []).map { $0.area(transform) }
                }
            }
            let points = mark.points.compactMap { p -> CGPoint? in
                if let pdfPoint { return pdfPoint(p) }
                guard let anchor else { return nil }
                return CGPoint(x: anchor.minX + p.x * anchor.height, y: anchor.minY + p.y * anchor.height)
            }
            if mark.tool == .sticker, let center = points.first, let data = mark.sticker {
                if cache[mark.id]?.0 != data,let photo=UIImage(data:data) { cache[mark.id]=(data,photo) }
                if cache[mark.id]?.0 != data, let drawing = try? PKDrawing(data: data), !drawing.bounds.isEmpty {
                    let bounds = drawing.bounds.insetBy(dx: -3, dy: -3)
                    let scale = min(3, 820 / max(1, max(bounds.width, bounds.height)))
                    UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                        cache[mark.id] = (data, drawing.image(from: bounds, scale: scale))
                    }
                }
                guard let image = cache[mark.id]?.1 else { continue }
                let length = max(72, min(125, (anchor?.height ?? 28) * 3.8)) * (mark.stickerScale ?? 1)
                let scale = length / max(1, max(image.size.width, image.size.height))
                let w = image.size.width * scale, h = image.size.height * scale
                var box = CGRect(x: center.x - w/2, y: center.y - h/2, width: w, height: h)
                if pdfPoint == nil && mark.stickerScale == nil {
                    box.origin.x = min(max(0, box.minX), max(0, self.bounds.width - w))
                    box.origin.y = min(max(0, box.minY), max(0, self.bounds.height - h))
                }
                shape.picture = image
                shape.box = box
            } else if mark.tool == .favorite, let first = anchor {
                shape.picture = UIImage(systemName: "heart.fill")?.withTintColor(InkColor.seal.printed(on: night ? .night : .paper),
                                                                                  renderingMode: .alwaysOriginal)
                shape.box = CGRect(x: max(1,first.minX - 23), y: first.midY - 9, width: 18, height: 17)
            } else if mark.tool == .highlight {
                let h = mark.strokeWidth ?? max(18, min(49, (anchor?.height ?? 28) * 1.12))
                path.lineWidth = h
                var trails = [[CGPoint]]()
                if points.count > 1 { trails = [points] }
                else {
                    // Older highlights only stored a text range.
                    for word in words {
                        let p = CGPoint(x: word.rect.minX - 2, y: word.rect.midY)
                        let q = CGPoint(x: word.rect.maxX + 2, y: word.rect.midY + 0.5)
                        if let prior = trails.last?.last, abs(p.y - prior.y) < h * 0.38, p.x >= prior.x - 6, p.x - prior.x < h {
                            trails[trails.count-1].append(q)
                        } else { trails.append([p, q]) }
                    }
                }
                for trail in trails {
                    shape.strips += MarkerPaint.bands(trail, thickness: h)
                    if let p = trail.first { path.move(to: p) }
                    for p in trail.dropFirst() { path.addLine(to: p) }
                }
            } else if mark.tool.freehand {
                for (i,p) in points.enumerated() {
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                if points.count == 1, let p = points.first { path.addLine(to: CGPoint(x: p.x+0.2,y:p.y)) }
                path.lineWidth = mark.strokeWidth ?? (mark.tool == .pencil ? 1.65 : 3)
            } else {
                for word in words {
                    path.move(to: CGPoint(x: word.rect.minX, y: word.rect.maxY-1))
                    path.addLine(to: CGPoint(x: word.rect.maxX, y: word.rect.maxY-1))
                }
                path.lineWidth = mark.strokeWidth ?? 1.6
                if mark.tool == .note {
                    path.setLineDash([2,4], count: 2, phase: 0)
                    if let first = anchor {
                        path.append(UIBezierPath(ovalIn: CGRect(x: first.minX-6,y:first.minY,width:5,height:5)))
                    }
                }
            }
            if !path.isEmpty || shape.picture != nil { drawings.append(shape) }
        }
        setNeedsDisplay()
    }

    func hit(_ points: [CGPoint]) -> Annotation? {
        for p in points { if let (mark,_) = sticker(at:p) { return mark } }
        for shape in drawings.reversed() where shape.mark.tool != .sticker {
            if let box = shape.box, points.contains(where: { box.insetBy(dx: -5, dy: -5).contains($0) }) { return shape.mark }
            let zone = shape.hit.cgPath.copy(strokingWithWidth: max(26, shape.hit.lineWidth), lineCap: .round,
                                             lineJoin: .round, miterLimit: 2)
            if points.contains(where: { point in
                zone.contains(point) && !shape.masks.contains(where: { $0.contains(point) })
            }) { return shape.mark }
        }
        return nil
    }

    override func draw(_ rect: CGRect) {
        for item in drawings {
            if let image = item.picture, let box = item.box {
                guard item.mark.tool == .sticker, let ctx=UIGraphicsGetCurrentContext() else {image.draw(in:box);continue}
                let transform = preview?.id == item.mark.id ? preview : nil
                let center = transform?.center ?? CGPoint(x:box.midX,y:box.midY)
                let factor = (transform?.scale ?? item.mark.stickerScale ?? 1)/max(0.01,item.mark.stickerScale ?? 1)
                let w=box.width*factor, h=box.height*factor
                let target=CGRect(x:-w/2,y:-h/2,width:w,height:h)
                ctx.saveGState()
                ctx.translateBy(x:center.x,y:center.y)
                ctx.rotate(by:transform?.angle ?? item.mark.stickerAngle ?? 0)
                if choosing || transform != nil {
                    let p=UIBezierPath(roundedRect:target.insetBy(dx:-7,dy:-7),cornerRadius:5)
                    let tint:UIColor = InkMode.active ? .black : .systemOrange
                    tint.withAlphaComponent(0.12).setFill();p.fill()
                    tint.setStroke();p.lineWidth=1.6;p.setLineDash([6,3],count:2,phase:0);p.stroke()
                }
                if transform != nil {ctx.setShadow(offset:CGSize(width:1,height:5),blur:8,color:UIColor.black.withAlphaComponent(0.24).cgColor)}
                image.draw(in:target)
                ctx.restoreGState()
            }
            else if let context = UIGraphicsGetCurrentContext() {
                let live = item.transform == nil ? nil : liveCut
                let masked = live != nil || !item.masks.isEmpty
                if masked {
                    let gap = item.hit.lineWidth + 4
                    context.saveGState()
                    context.clip(to: item.hit.bounds.insetBy(dx: -gap, dy: -gap))
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                }
                if !item.strips.isEmpty { MarkerPaint.paint(item.strips, color: item.color) }
                else {
                    let opacity: CGFloat = item.mark.tool == .pencil ? 0.7 : 1
                    item.color.withAlphaComponent(opacity).setStroke()
                    item.hit.stroke()
                }
                if masked {
                    context.setBlendMode(.clear)
                    for mask in item.masks { context.addPath(mask); context.fillPath() }
                    if let live { context.addPath(live); context.fillPath() }
                    context.endTransparencyLayer()
                    context.restoreGState()
                }
            }
        }
    }
}
