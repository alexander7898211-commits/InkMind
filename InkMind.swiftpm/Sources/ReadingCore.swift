import Foundation
import CoreGraphics

enum PageGesture {
    case question, heart

    /// A loop and a heart both close. Look for two distinct lobes, a notch
    /// between them and a tapered lower half before treating a loop as a heart.
    static func recognize(_ path: [CGPoint]) -> PageGesture? {
        guard path.count >= 6, let start = path.first, let end = path.last else { return nil }
        let box = path.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard box.width >= 21, box.height >= 28 else { return nil }
        let ratio = box.width / box.height
        func normal(_ p: CGPoint) -> CGPoint {
            CGPoint(x: (p.x - box.minX) / box.width, y: (p.y - box.minY) / box.height)
        }
        let a = normal(start), b = normal(end)
        var points = [a]
        for p in path.dropFirst() {
            let from = points.last!, to = normal(p)
            let count = max(1, Int(hypot(to.x-from.x, to.y-from.y) * 55))
            for n in 1...count {
                let t = CGFloat(n) / CGFloat(count)
                points.append(CGPoint(x: from.x + (to.x-from.x)*t, y: from.y + (to.y-from.y)*t))
            }
        }
        if (0.32...1.4).contains(ratio), a.x < 0.38, a.y < 0.51, b.y > 0.75,
           (0.19...0.83).contains(b.x),
           let crown = points.firstIndex(where: { $0.x > 0.85 && $0.y < 0.47 }),
           let neck = points[crown...].firstIndex(where: { $0.x < 0.68 && $0.y > 0.41 && $0.y < 0.84 }),
           points[neck...].allSatisfy({ $0.x > 0.09 && $0.x < 0.83 && $0.y >= points[neck].y - 0.1 }),
           points.contains(where: { $0.y < 0.13 && $0.x > 0.18 && $0.x < 0.85 }) {
            return .question
        }
        guard (0.63...1.85).contains(ratio), hypot(a.x-b.x, a.y-b.y) < 0.35 else { return nil }
        let top = points.filter { $0.y < 0.5 }
        guard let left = top.filter({ $0.x < 0.40 }).map(\.y).min(),
              let right = top.filter({ $0.x > 0.60 }).map(\.y).min(),
              let notch = top.filter({ (0.42...0.58).contains($0.x) }).map(\.y).max(),
              notch > max(left, right) + 0.09, max(left, right) < 0.24 else { return nil }
        let tip = points.filter { $0.y > 0.9 }.map(\.x)
        guard let lo = tip.min(), let hi = tip.max(), hi - lo < 0.37, lo > 0.09, hi < 0.91 else { return nil }
        return .heart
    }

    static func paragraph(_ text: String, at point: Int, within visible: NSRange) throws -> Passage {
        let ns = text as NSString
        guard point >= 0, point < ns.length else { throw SelectionError.missed }
        let paragraph = ns.paragraphRange(for: NSRange(location: point, length: 0))
        let part = NSIntersectionRange(paragraph, visible)
        guard part.length > 0 else { throw SelectionError.missed }
        let lower = max(part.location, min(point - 740, NSMaxRange(part) - 1596))
        let span = ns.rangeOfComposedCharacterSequences(for: NSRange(location: lower,
                                        length: min(1596, NSMaxRange(part) - lower)))
        let contextStart = max(0, span.location - 750)
        let context = ns.rangeOfComposedCharacterSequences(for: NSRange(location: contextStart,
                                              length: span.location - contextStart))
        return Passage(range: span, text: ns.substring(with: span).trimmingCharacters(in: .whitespacesAndNewlines),
                       context: ns.substring(with: context), action: .simplify)
    }
}

/// Each offset refers to the same UTF-16 indices as the annotations. PDF
/// entries each represent a single printed page.
struct PageAddress: Equatable, Codable {
    let section: Int
    let range: NSRange
    let length: Int
    var fraction: Double { Double(range.location) / Double(max(1, length)) }
}

struct Chapter: Identifiable, Codable {
    var id = UUID()
    let title: String
    let index: Int
    var offset = 0
    var kind = "главы"
    func containsStart(_ part: Int, _ point: Int) -> Bool {
        (index, offset) <= (part, point)
    }
    static func scan(_ text: String, section: Int, headings: Set<String>) -> [Chapter] {
        let ns = text as NSString
        var start = 0
        var result = [Chapter]()
        while start < ns.length {
            let range = ns.lineRange(for:NSRange(location:start,length:0))
            let line = ns.substring(with:range).trimmingCharacters(in:.whitespacesAndNewlines)
            if !line.isEmpty && line.count < 180 && (headings.contains(line) ||
                line.range(of:#"^(глава|часть|книга|пролог|эпилог|chapter|part)\b"#,
                           options:[.regularExpression,.caseInsensitive]) != nil) {
                result.append(Chapter(title:line,index:section,offset:start))
            }
            start = NSMaxRange(range)
        }
        return result
    }
    static func finish(_ chapters: [Chapter], count: Int, pdf: Bool) -> [Chapter] {
        var items = chapters
        if items.isEmpty {
            return (0..<count).map { Chapter(title:(pdf ? "Страница " : "Часть ") + String($0+1), index:$0,
                                             kind:pdf ? "страницы" : "части") }
        }
        if let first = items.first, first.index != 0 || first.offset != 0 {
            items.insert(Chapter(title:"Начало книги",index:0,kind:"вступления"),at:0)
        }
        return items
    }
}

struct PageMap: Codable {
    var chapters = [Chapter]()
    var signature = ""
    var partCount: Int { starts.count }
    func chapter(_ index: Int) -> Int? {
        guard pages.indices.contains(index) else { return nil }
        let page = pages[index]
        return chapters.lastIndex { $0.containsStart(page.section,page.range.location) }
    }
    func chapterRemaining(_ index: Int) -> Int? {
        guard let n = chapter(index) else { return nil }
        guard chapters.indices.contains(n+1) else { return remaining(from:index) }
        let boundary = chapters[n+1]
        let end = page(boundary.index,boundary.offset)
        guard pages.indices.contains(end), end >= index else { return nil }
        return cumulative[end] - cumulative[index] + max(0, boundary.offset - pages[end].range.location)
    }

    var pages: [PageAddress] = []
    private var starts = [Int]()
    private var cumulative = [0]
    var count: Int { pages.count }
    private(set) var leaves = 0
    var averageLeaf: Double { Double(cumulative.last ?? 0) / Double(max(1, leaves)) }
    mutating func add(section: Int, ranges: [NSRange], length: Int, leaves: Int? = nil) {
        self.leaves += max(1, leaves ?? ranges.count)
        starts.append(pages.count)
        let spans = ranges.isEmpty ? [NSRange(location: 0, length: max(1, length))] : ranges
        for span in spans {
            pages.append(PageAddress(section: section, range: span, length: length))
            cumulative.append(cumulative.last! + max(1, span.length))
        }
    }

    func page(_ section: Int, _ offset: Int) -> Int {
        guard starts.indices.contains(section) else { return 0 }
        let end = section + 1 == starts.count ? count : starts[section + 1]
        return (starts[section]..<end).last { pages[$0].range.location <= offset } ?? starts[section]
    }

    func remaining(from index: Int) -> Int {
        guard pages.indices.contains(index) else { return 0 }
        return cumulative.last! - cumulative[index]
    }

    static func seek(_ x: CGFloat, width: CGFloat, count: Int, origin: Int? = nil) -> Int {
        let index: Int
        if let origin { index = origin + Int((x / 8).rounded()) }
        else { index = Int((x / max(1, width) * CGFloat(max(0, count - 1))).rounded()) }
        return max(0, min(index, count - 1))
    }
}

struct ReadingRecord: Codable {
    var seconds = 0.0
    var byDay = [String: Double]()
    var pageTurns = 0
    var secondsPerUnit: Double?
    var samples = 0
    private var recent = [Double]()

    mutating func recordTime(_ interval: Double, day: String) {
        guard interval > 0, interval <= 180 else { return }
        seconds += interval
        byDay[day, default: 0] += interval
    }
    mutating func pace(units: Int, duration: Double, forward: Bool) {
        guard forward, units > 0, (3...180).contains(duration) else { return }
        let measured = duration / Double(units)
        pageTurns += 1
        recent.append(measured)
        if recent.count > 16 { recent.removeFirst() }
        // A rolling median limits the effect of a skimmed page or a pause.
        // Weight newer observations more as the reader's pace changes.
        let sorted = recent.sorted()
        let midpoint = sorted.count / 2
        let median = (sorted[midpoint] + sorted[(sorted.count - 1) / 2]) / 2
        var weighted = 0.0, sum = 0.0
        for (i, value) in recent.enumerated() {
            let weight = Double(i + 1)
            weighted += weight * min(median * 1.8, max(median * 0.55, value))
            sum += weight
        }
        secondsPerUnit = weighted / sum
        samples += 1
    }
    func pagesPerMinute(_ map: PageMap) -> Double? {
        guard samples >= 2, let speed = secondsPerUnit, speed > 0, map.averageLeaf > 0 else { return nil }
        return 60 / (speed * map.averageLeaf)
    }
    func estimate(_ units: Int) -> Int? {
        guard samples >= 2, let speed = secondsPerUnit, units > 0 else { return nil }
        return max(1, Int(ceil(Double(units) * speed / 60)))
    }
}

enum WritingAlphabet {
    /// Vision rectangles in pixel coordinates, with the origin at bottom left.
    /// Keep a line break for different baselines, not for individual glyphs.
    static func join(_ parts:[String],boxes:[CGRect]) -> String {
        guard parts.count==boxes.count else{return parts.joined(separator:"\n")}
        var rows=[[Int]]()
        for i in boxes.indices.sorted(by:{boxes[$0].midY > boxes[$1].midY}) {
            if let last=rows.last?.first,
               abs(boxes[i].midY-boxes[last].midY) <= max(boxes[i].height,boxes[last].height)*0.46 {
                rows[rows.count-1].append(i)
            } else {rows.append([i])}
        }
        return rows.map { row in
            var previous:Int?
            var line=""
            for i in row.sorted(by:{boxes[$0].minX < boxes[$1].minX}) {
                if let p=previous {
                    let gap=boxes[i].minX-boxes[p].maxX
                    let single=parts[p].count==1 || parts[i].count==1
                    let limit=min(boxes[p].height,boxes[i].height)*(single ? 0.21:0.065)
                    let punctuation=parts[i].first.map { ",.!?:…)»".contains($0) } ?? false
                    if gap > limit && !punctuation {line+=" "}
                }
                line+=parts[i]
                previous=i
            }
            return line
        }.joined(separator:"\n")
    }

    // Only harmonise look-alike characters within a mixed-alphabet word.
    static func repair(_ source:String,language:String?) -> String {
        guard language == "ru" || language == "en" else { return source }
        let pairs = zip("ABCEHKMOPTXaceopxy","АВСЕНКМОРТХасеорху")
        let mapping = Dictionary(uniqueKeysWithValues:pairs.map { language == "ru" ? ($0.0,$0.1) : ($0.1,$0.0) })
        var word = "", result = ""
        func flush() {
            if word.unicodeScalars.contains(where:{ (0x400...0x4FF).contains($0.value) }),
               word.unicodeScalars.contains(where:{ $0.value < 128 }) {
                result += String(word.map { mapping[$0] ?? $0 })
            } else { result += word }
            word = ""
        }
        for c in source {
            if c.isLetter { word.append(c) } else { flush(); result.append(c) }
        }
        flush()
        return result
    }
}
