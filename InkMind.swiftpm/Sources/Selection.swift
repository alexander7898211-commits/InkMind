import Foundation
import CoreGraphics

struct WordBox {
    let range: NSRange
    let rect: CGRect
}

struct Passage: Identifiable {
    let id = UUID()
    let range: NSRange
    let text: String
    let context: String
    let action: ReadingAction
}

enum ReadingAction: String, CaseIterable {
    case explain = "Объяснить"
    case meaning = "Значение"
    case simplify = "Проще"
    case summarize = "Суть"
    case translate = "Перевод"

    var prompt: String {
        switch self {
        case .meaning: return "Дай словарное значение слова или устойчивого выражения. Если значений несколько, перечисли основные и дай короткий пример."
        case .explain: return "Дай определение в этом контексте. Если это имя, поясни роль по фрагменту."
        case .simplify: return "Объясни смысл выделенного простыми словами."
        case .summarize: return "Кратко перескажи только выделенное, сохрани основную мысль."
        case .translate: return "Переведи выделенное на русский с учётом контекста. Если уже по-русски, на английский."
        }
    }
}

enum SelectionError: LocalizedError {
    case missed, tooLong
    var errorDescription: String? {
        switch self {
        case .missed: return "Не удалось выделить текст. Обведите слово плотнее или дважды коснитесь его."
        case .tooLong: return "Выделите фрагмент покороче, до 1 600 знаков."
        }
    }
}

enum InkSelection {
    static func words(in text: String, range: NSRange, box: @escaping (NSRange) -> CGRect?) -> [WordBox] {
        let source = text as NSString
        var result: [WordBox] = []
        source.enumerateSubstrings(in: range, options: [.byWords, .substringNotRequired]) { _, span, _, _ in
            if let rect = box(span), rect.width > 0, rect.height > 0, !rect.isInfinite {
                result.append(WordBox(range: span, rect: rect))
            }
        }
        return result
    }

    static func select(path: [CGPoint], words: [WordBox], text: String) throws -> Passage {
        guard let start = path.first, let end = path.last else { throw SelectionError.missed }
        let bounds = path.reduce(CGRect(origin: start, size: .zero)) {
            $0.union(CGRect(origin: $1, size: .zero))
        }
        let hits: [WordBox]
        let underline = bounds.width > 16 && abs(end.x - start.x) > bounds.width * 0.65
            && bounds.height < max(24, bounds.width * 0.22)
        if max(bounds.width, bounds.height) < 10 {
            let near = words.filter { $0.rect.insetBy(dx: -6, dy: -5).contains(start) }
            hits = near.min(by: { distance(start, $0.rect) < distance(start, $1.rect) }).map { [$0] } ?? []
        } else if underline {
            hits = words.filter { word in
                let r = word.rect
                guard r.midX >= bounds.minX - 4, r.midX <= bounds.maxX + 4 else { return false }
                let y = lineY(path, at: r.midX) ?? bounds.midY
                return y >= r.midY && y <= r.maxY + min(12, r.height * 0.45)
            }
        } else {
            hits = words.filter { word in
                let r = word.rect
                guard r.intersects(bounds) else { return false }
                return [0.5, 0.25, 0.75].contains { x in
                    contains(CGPoint(x: r.minX + r.width * CGFloat(x), y: r.midY), in: path)
                }
            }
        }
        guard let first = hits.first, let last = hits.last else { throw SelectionError.missed }
        let source = text as NSString
        let span = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
        guard span.length > 0, NSMaxRange(span) <= source.length else { throw SelectionError.missed }
        guard span.length <= 1600 else { throw SelectionError.tooLong }
        let lower = max(0, span.location - 750)
        let contextRange = source.rangeOfComposedCharacterSequences(for:
            NSRange(location: lower, length: span.location - lower))
        let action: ReadingAction = underline ? .simplify : (hits.count == 1 ? .explain : (hits.count > 16 ? .summarize : .simplify))
        return Passage(range: span, text: source.substring(with: span), context: source.substring(with: contextRange), action: action)
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(0, abs(p.x - r.midX) - r.width / 2), max(0, abs(p.y - r.midY) - r.height / 2))
    }

    private static func lineY(_ points: [CGPoint], at x: CGFloat) -> CGFloat? {
        for (a, b) in zip(points, points.dropFirst()) where min(a.x, b.x) <= x && max(a.x, b.x) >= x && a.x != b.x {
            return a.y + (x - a.x) * (b.y - a.y) / (b.x - a.x)
        }
        return nil
    }

    private static func contains(_ point: CGPoint, in polygon: [CGPoint]) -> Bool {
        var inside = false
        var previous = polygon[polygon.count - 1]
        for next in polygon {
            if (next.y > point.y) != (previous.y > point.y) {
                let x = next.x + (previous.x - next.x) * (point.y - next.y) / (previous.y - next.y)
                if point.x < x { inside.toggle() }
            }
            previous = next
        }
        return inside
    }
}

/// A board is two roughly vertical and two roughly horizontal intersecting strokes.
enum GridRules {
    static let lines = [[0,1,2], [3,4,5], [6,7,8], [0,3,6], [1,4,7], [2,5,8], [0,4,8], [2,4,6]]
    static func board(_ strokes: [[CGPoint]]) -> CGRect? {
        guard strokes.count == 4 else { return nil }
        var h = [CGRect](), v = [CGRect]()
        for points in strokes {
            let frame = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            if frame.height > 68 && frame.height > 3 * frame.width { v.append(frame) }
            else if frame.width > 68 && frame.width > 3 * frame.height { h.append(frame) }
            else { return nil }
        }
        guard v.count == 2, h.count == 2 else { return nil }
        for a in h {
            for b in v where !a.insetBy(dx: -10, dy: -10).intersects(b.insetBy(dx: -10, dy: -10)) { return nil }
        }
        let dx = abs(v[1].midX - v[0].midX), dy = abs(h[1].midY - h[0].midY)
        guard min(dx, dy) >= 24, max(dx, dy) < min(dx, dy) * 2.2 else { return nil }
        return CGRect(x: min(v[0].midX, v[1].midX) - dx, y: min(h[0].midY, h[1].midY) - dy,
                      width: dx * 3, height: dy * 3)
    }

    static func wins(_ cells: [Int], _ sign: Int) -> [[Int]] {
        lines.filter { line in line.allSatisfy { cells[$0] == sign } }
    }

    static func move(_ cells: [Int], _ sign: Int) -> Int? {
        let open = cells.indices.filter { cells[$0] == 0 }
        for side in [sign, -sign] {
            for i in open {
                var test = cells
                test[i] = side
                if !wins(test, side).isEmpty { return i }
            }
        }
        return open.randomElement()
    }

    static func crossed(_ path: [CGPoint], centers: [CGPoint], radius: CGFloat) -> Bool {
        guard path.count > 1, centers.count == 3 else { return false }
        let forward = (path.last!.x - path.first!.x) * (centers[2].x - centers[0].x)
            + (path.last!.y - path.first!.y) * (centers[2].y - centers[0].y) >= 0
        let points = forward ? path : Array(path.reversed())
        var next = 0
        for (a, b) in zip(points, points.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y
            while next < 3 {
                let p = centers[next]
                let t = min(1, max(0, ((p.x-a.x)*dx + (p.y-a.y)*dy) / max(0.01, dx*dx + dy*dy)))
                if hypot(a.x + t*dx - p.x, a.y + t*dy - p.y) > radius { break }
                next += 1
            }
        }
        return next == 3
    }
}
