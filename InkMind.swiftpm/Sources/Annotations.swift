import SwiftUI

enum MarkTool: String, Codable, CaseIterable {
    case pencil = "Карандаш", pen = "Ручка", highlight = "Маркер"
    case underline = "Подчеркнуть", note = "Заметка", erase = "Ластик"
    var symbol: String {
        switch self {
        case .pencil: return "pencil"
        case .pen: return "pencil.tip"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .note: return "note.text"
        case .erase: return "eraser"
        }
    }
    var freehand: Bool { self == .pencil || self == .pen }
}

enum Pigment: String, CaseIterable, Codable {
    case graphite = "Графит", indigo = "Индиго", ochre = "Охра"
    func color(_ night: Bool) -> UIColor {
        switch self {
        case .graphite: return night ? Paper.night.ink : Paper.paper.ink
        case .indigo: return night ? UIColor(red: 0.6, green: 0.76, blue: 1, alpha: 1)
            : UIColor(red: 0.16, green: 0.29, blue: 0.5, alpha: 1)
        case .ochre: return night ? UIColor(red: 1, green: 0.76, blue: 0.46, alpha: 1)
            : UIColor(red: 0.68, green: 0.32, blue: 0.08, alpha: 1)
        }
    }
}

struct Annotation: Identifiable, Codable, Equatable {
    var id = UUID()
    let section: Int
    let range: NSRange
    let quote: String
    let tool: MarkTool
    var pigment: Pigment
    var points = [CGPoint]()
    var comment = ""
    var bookmark: Bool?
    var date: Date?
}

@MainActor
final class Marks: ObservableObject {
    @Published private(set) var items = [Annotation]()
    @Published var error: String?
    private let file: URL
    private var writable = true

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
        do {
            try JSONEncoder().encode(copy).write(to: file, options: [.atomic, .completeFileProtection])
            items = copy
        } catch { self.error = error.localizedDescription }
    }
}

struct MarkEditor: View {
    @State var mark: Annotation
    let save: (Annotation) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @FocusState private var writing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button("Отмена") { dismiss() }
                Spacer()
                Button("Сохранить") { save(mark); dismiss() }.bold()
            }
            Text("«\(mark.quote)»").font(.system(.title3, design: .serif)).lineLimit(4)
            Hairline()
            if mark.bookmark == true {
                Picker("Цвет ленты", selection: $mark.pigment) {
                    ForEach(Pigment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                TextField("Название закладки", text: $mark.comment).focused($writing)
                Spacer()
            } else {
            TextEditor(text: $mark.comment).scrollContentBackground(.hidden).focused($writing)
                .font(.system(.body, design: .serif)).accessibilityLabel("Текст заметки")
            }
        }.padding(24).printed(on: paper).onAppear { writing = true }
            .presentationDetents([.medium, .large])
    }
}

/// A stroke in a reflowable book is anchored to a word and measured in units
/// of its line height. A PDF stroke uses native PDF page coordinates.
final class Marginalia: UIView {
    private var drawings: [(Annotation, UIBezierPath, UIColor)] = []
    func render(_ marks: [Annotation], boxes: [WordBox], night: Bool,
                pdfPoint: ((CGPoint) -> CGPoint)?) {
        drawings = []
        for mark in marks {
            let path = UIBezierPath()
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            let ink = mark.pigment.color(night)
            var color = ink
            let words = boxes.filter { NSIntersectionRange($0.range, mark.range).length > 0 }
            if mark.tool.freehand {
                let origin = words.first?.rect
                guard pdfPoint != nil || origin != nil else { continue }
                for (i, p) in mark.points.enumerated() {
                    let point: CGPoint
                    if let pdfPoint { point = pdfPoint(p) }
                    else if let origin {
                        point = CGPoint(x: origin.minX + p.x * origin.height, y: origin.minY + p.y * origin.height)
                    } else { continue }
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.lineWidth = mark.tool == .pencil ? 1.65 : 3
                if mark.tool == .pencil { color = ink.withAlphaComponent(0.7) }
            } else {
                for word in words {
                    let rect = word.rect
                    let y = mark.tool == .highlight ? rect.midY : rect.maxY - 1
                    path.move(to: CGPoint(x: rect.minX, y: y))
                    path.addLine(to: CGPoint(x: rect.maxX, y: y))
                    path.lineWidth = mark.tool == .highlight ? rect.height * 0.83 : 1.6
                }
                if mark.tool == .highlight { color = ink.withAlphaComponent(0.22) }
                if mark.tool == .note {
                    path.setLineDash([2, 4], count: 2, phase: 0)
                    if let first = words.first?.rect {
                        path.append(UIBezierPath(ovalIn: CGRect(x: first.minX - 6, y: first.minY, width: 5, height: 5)))
                    }
                }
            }
            if !path.isEmpty { drawings.append((mark, path, color)) }
        }
        setNeedsDisplay()
    }

    func hit(_ points: [CGPoint]) -> Annotation? {
        for (mark, path, _) in drawings.reversed() {
            let zone = path.cgPath.copy(strokingWithWidth: max(26, path.lineWidth), lineCap: .round,
                                        lineJoin: .round, miterLimit: 2)
            if points.contains(where: { zone.contains($0) }) { return mark }
        }
        return nil
    }
    override func draw(_ rect: CGRect) {
        for (_, path, color) in drawings { color.setStroke(); path.stroke() }
    }
}
