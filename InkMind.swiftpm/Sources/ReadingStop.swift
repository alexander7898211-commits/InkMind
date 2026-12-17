import Foundation

/// Stores indexes and a layout-independent location. No excerpt is persisted.
struct ReadingPoint: Codable {
    let section: Int
    let offset: Int
    let length: Int
    let savedPosition: Double

    var fraction: Double { Double(offset) / Double(max(1, length)) }
    func matches(_ position: Double) -> Bool {
        offset >= 0 && offset < length && position.isFinite &&
        Double(section) == floor(position) && abs(savedPosition - position) < 0.0000001
    }
}

enum ReadingEstimate {
    static func word(_ words: [Int], base: Int, elapsed: Double, explicit: Bool, pace: Double?,
                     units: Int, pdf: Bool) -> Int? {
        guard !words.isEmpty, explicit || elapsed >= 3 else { return nil }
        // A tap or selection is stronger evidence than the time spent on a page.
        let seconds = min(180.0,max(0,elapsed - (explicit ? 12 : 1)))
        let duration = (pace ?? 0) * Double(pdf ? 1 : units)
        let rate = duration > 0 ? min(7, max(0.7, Double(words.count) / duration)) : 3
        let first = words.lastIndex(where: { $0 <= base }) ?? 0
        return words[min(words.count - 1, first + Int(seconds * rate))]
    }

    static func group(around index: Int, total: Int) -> Range<Int> {
        let start = min(max(0, index - 2), max(0, total - 3))
        return start..<min(total, start + 3)
    }
}

@MainActor final class ReadingStop {
    private let key: String
    private let pdf: Bool
    private var point: ReadingPoint?
    private var section = -1
    private var length = 0
    private var position = 0.0
    private var span = NSRange()
    private var words = [Int]()
    private var base = 0
    private var elapsed = 0.0
    private var started: TimeInterval?
    private var explicit = false
    private var active = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    static var enabled: Bool { UserDefaults.standard.object(forKey: "readingStop") as? Bool ?? true }
    static func previous(_ key: String, position: Double) -> ReadingPoint? {
        guard enabled, let data = UserDefaults.standard.data(forKey: key + ".line"),
              let point = try? JSONDecoder().decode(ReadingPoint.self, from: data),
              point.matches(position) else { return nil }
        return point
    }

    init(key: String, position: Double, pdf: Bool) {
        self.key = key
        self.pdf = pdf
        point = Self.previous(key, position: position)
    }

    func display(section: Int, text: String, span: NSRange, fraction: Double) {
        guard section != self.section || self.span != span || length != text.utf16.count else { return }
        let length = text.utf16.count
        let resume = point.flatMap { value -> Int? in
            guard value.section == section, value.length == length, NSLocationInRange(value.offset, span) else { return nil }
            return value.offset
        }
        self.length = length
        self.section = section
        self.span = span
        position = Double(section) + fraction
        elapsed = 0
        started = active ? now : nil
        words = []
        explicit = resume != nil
        base = resume ?? span.location
        guard span.length > 0, span.length < 60000, NSMaxRange(span) <= length else { return }
        (text as NSString).enumerateSubstrings(in: span, options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            self.words.append(range.location)
        }
    }

    func mark(_ offset: Int) {
        guard Self.enabled, NSLocationInRange(offset, span), !words.isEmpty else { return }
        base = offset
        explicit = true
        elapsed = 0
        started = active ? now : nil
        save(pace: nil)
    }

    func reading(_ value: Bool, pace: Double?) {
        guard value != active else { return }
        active = value
        if value { started = now }
        else {
            if let started { elapsed += max(0,now - started) }
            started = nil
            save(pace: pace)
        }
    }

    func save(pace: Double?) {
        let duration = elapsed + (started.map { max(0,now - $0) } ?? 0)
        guard Self.enabled, let offset = ReadingEstimate.word(words, base: base, elapsed: duration, explicit: explicit,
            pace: pace, units: span.length, pdf: pdf) else { return }
        let value = ReadingPoint(section: section, offset: offset, length: length, savedPosition: position)
        point = value
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key + ".line")
        }
    }

    var highlight: Int? {
        guard Self.enabled, let point, point.section == section, point.length == length,
              NSLocationInRange(point.offset,span) else { return nil }
        return point.offset
    }
}
