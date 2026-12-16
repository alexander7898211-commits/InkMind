import SwiftUI

enum ReadingDates {
    static func key(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func duration(_ seconds: Double) -> String {
        let value = Int(seconds)
        if value == 0 { return "0 мин" }
        if value < 60 { return "\(value) с" }
        if value < 3600 { return "\(value / 60) мин" }
        return "\(value / 3600) ч \(value / 60 % 60) мин"
    }
}

extension Book {
    var recordFile: URL { folder.appendingPathComponent("reading-time.json") }
    func record() -> ReadingRecord? {
        guard FileManager.default.fileExists(atPath: recordFile.path) else { return ReadingRecord() }
        guard let data = try? Data(contentsOf: recordFile) else { return nil }
        return try? JSONDecoder().decode(ReadingRecord.self, from: data)
    }
}

@MainActor
final class ReadingMeter: ObservableObject {
    @Published private(set) var record: ReadingRecord
    @Published private(set) var map = PageMap()
    @Published var storageWarning: String?
    private let book: Book
    private let writable: Bool
    private var start: TimeInterval?
    private var savedTime: TimeInterval?
    private var paceEligible = true
    private var signature = ""
    private var calculation: Task<Void, Never>?

    init(book: Book) {
        self.book = book
        let stored = book.record()
        writable = stored != nil
        record = stored ?? ReadingRecord()
    }

    func measure(size: CGSize, columns: Int, style: Typography) {
        let key = book.isPDF ? "pdf" : "\(size)-\(columns)-\(style.size)-\(style.spacing)-\(style.typeface)"
        guard signature != key else { return }
        signature = key
        map = PageMap()
        calculation?.cancel()
        let current = book
        calculation = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            // Each section uses an independent layout stack, never shared
            // with a displayed page. Retain only offsets after measuring it.
            let work = Task.detached(priority: .utility) { () -> PageMap in
                var result = PageMap()
                for n in 0..<current.count {
                    if Task.isCancelled { break }
                    if current.isPDF {
                        result.add(section: n, ranges: [NSRange(location: 0, length: 1)], length: 1)
                        continue
                    }
                    autoreleasepool {
                        let s = (try? String(contentsOf: current.section(n), encoding: .utf8)) ?? ""
                        let text = Typesetter.typeset(s, style)
                        let spans = Typesetter.pages(text, size: size)
                        var ranges = [NSRange]()
                        for i in stride(from: 0, to: spans.count, by: max(1,columns)) {
                            let end = min(i + columns - 1, spans.count - 1)
                            ranges.append(NSUnionRange(spans[i], spans[end]))
                        }
                        result.add(section: n, ranges: ranges, length: text.length, leaves: spans.count)
                    }
                }
                return result
            }
            let pages = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            if !Task.isCancelled, self?.signature == key { self?.map = pages }
        }
    }

    func active(_ flag: Bool) {
        if flag {
            if start == nil {
                let now = ProcessInfo.processInfo.systemUptime
                start = now
                savedTime = now
            }
        } else {
            guard start != nil else { return }
            checkpoint()
            start = nil
            savedTime = nil
            paceEligible = false
        }
    }

    func checkpoint() {
        guard let start, let last = savedTime else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let counted = min(start + 180, now) - last
        guard counted > 0 else { return }
        var copy = record
        let day = Calendar.current.startOfDay(for: Date())
        let today = min(counted, max(0, Date().timeIntervalSince(day)))
        if today < counted { copy.recordTime(counted - today, day: ReadingDates.key(day.addingTimeInterval(-1))) }
        copy.recordTime(today, day: ReadingDates.key(Date()))
        record = copy
        savedTime = now
        persist()
    }

    func moved(units: Int, forward: Bool) {
        guard let start else { return }
        let now = ProcessInfo.processInfo.systemUptime
        checkpoint()
        if paceEligible && forward && Double(units) >= map.averageLeaf * 0.18 {
            record.pace(units: units, duration: now - start, forward: true)
            persist()
        }
        paceEligible = true
        self.start = now
        savedTime = now
    }

    func stop() {
        active(false)
        calculation?.cancel()
        signature = ""
    }

    private func persist() {
        guard writable else { storageWarning = "Не удалось открыть журнал чтения."; return }
        do {
            try JSONEncoder().encode(record).write(to: book.recordFile, options: [.atomic, .completeFileProtection])
        } catch { storageWarning = error.localizedDescription }
    }
}

struct PageRail: View {
    let count: Int
    let current: Int
    let bookmarks: [(Int, Color)]
    let paper: Paper
    let jump: (Int) -> Void
    let searching: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var origin: Int?
    @State private var focused = false
    @State private var moved = false
    @State private var preview: Int?
    @State private var hold: Task<Void, Never>?
    @State private var lastChange = 0.0
    @State private var lastPage = -1

    private var selected: Int { min(max(0, count - 1), preview ?? current) }
    private func x(_ n: Int, width: CGFloat) -> CGFloat {
        8 + CGFloat(n) / CGFloat(max(1, count - 1)) * max(1, width - 16)
    }
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let center = geo.size.height / 2
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    func rule(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ thickness: CGFloat) {
                        var path = Path()
                        path.move(to: a); path.addLine(to: b)
                        ctx.stroke(path, with: .color(color), lineWidth: thickness)
                    }
                    let pointer = x(selected, width: w)
                    rule(CGPoint(x:8,y:center), CGPoint(x:w-8,y:center), paper.print.opacity(0.26), 1.25)
                    rule(CGPoint(x:8,y:center), CGPoint(x:pointer,y:center), paper.print, 2.2)
                    for (n,color) in bookmarks {
                        let dx = x(n,width:w)
                        rule(CGPoint(x:dx,y:center-12),CGPoint(x:dx,y:center+7),color,3.8)
                    }
                    let r = CGRect(x:pointer-6,y:center-6,width:12,height:12)
                    ctx.fill(Path(ellipseIn:r), with:.color(paper.print))
                    ctx.stroke(Path(ellipseIn:r), with:.color(paper.color), lineWidth:1.6)
                }
                if focused {
                    precision(width: w).offset(y: -58).transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
                } else if preview != nil {
                    Text("Стр. \(selected + 1)").font(.caption.monospacedDigit())
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(paper.color, in: Capsule())
                        .overlay(Capsule().stroke(paper.print.opacity(0.4),lineWidth:0.6))
                        .position(x: min(w-43, max(43,x(selected,width:w))), y: -11)
                }
            }.contentShape(Rectangle()).gesture(
                DragGesture(minimumDistance: 0).onChanged { event in
                    if origin == nil {
                        origin = current
                        lastPage = current
                        searching(true)
                        hold = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(330))
                            guard !Task.isCancelled, !moved, origin != nil else { return }
                            withAnimation(reduce ? nil : .easeInOut(duration: 0.18)) { focused = true }
                            preview = origin
                        }
                    }
                    if abs(event.translation.width) > 5 { moved = true; hold?.cancel() }
                    guard focused || moved else { return }
                    let candidate = focused
                        ? PageMap.seek(event.translation.width, width: w, count: count, origin: origin)
                        : PageMap.seek(event.location.x - 8, width: w-16, count: count)
                    preview = candidate
                    let now = ProcessInfo.processInfo.systemUptime
                    if lastPage != candidate && now - lastChange >= (focused ? 0.05 : 0.085) {
                        jump(candidate)
                        lastChange = now
                        lastPage = candidate
                    }
                }.onEnded { event in
                    let candidate = focused ? selected : PageMap.seek(event.location.x-8, width:w-16,count:count)
                    if candidate != lastPage { jump(candidate) }
                    endSeek()
                }
            )
        }.frame(height: 37)
            .accessibilityElement(children: .ignore).accessibilityLabel("Страница книги")
            .accessibilityValue("\(selected + 1) из \(count)")
            .accessibilityAdjustableAction { direction in
                jump(min(count-1, max(0,current + (direction == .increment ? 1 : -1))))
            }.onDisappear { endSeek() }
    }

    private func endSeek() {
        hold?.cancel()
        if origin != nil { searching(false) }
        origin = nil; moved = false; preview = nil
        withAnimation(reduce ? nil : .easeOut(duration: 0.14)) { focused = false }
    }

    private func precision(width: CGFloat) -> some View {
        let side = max(1, min(6, Int(width / 78)))
        return HStack(spacing: 0) {
            ForEach(-side...side, id: \.self) { i in
                let page = selected + i
                VStack(spacing: 5) {
                    Rectangle().fill(bookmarks.first(where: { $0.0 == page })?.1 ?? paper.print.opacity(0.55))
                        .frame(width: i == 0 ? 3 : 1, height: i == 0 ? 14 : 8)
                    Text("\(page + 1)").font(.system(size: i == 0 ? 16 : 12,weight: i == 0 ? .bold : .regular,design:.serif))
                }.opacity(page >= 0 && page < count ? 1 : 0).frame(maxWidth:.infinity)
            }
        }.frame(width: width,height:55).background(PaperStock(paper:paper))
            .overlay(Rectangle().stroke(paper.print.opacity(0.32),lineWidth:0.5))
            .allowsHitTesting(false)
    }
}

/// A short directional wash is drawn above the freshly laid-out page. Text
/// stays still and the touch target stays usable for consecutive turns.
struct PageTurn: View {
    let direction: Int
    @State private var slide = false
    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            ZStack {
                Color.black.opacity(slide ? 0 : 0.085)
                LinearGradient(colors: [.clear, .black.opacity(0.135), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: w * 0.46)
                    .offset(x: CGFloat(direction) * (slide ? -0.65 : 0.47) * w)
            }.clipped().onAppear {
                withAnimation(.easeOut(duration: 0.32)) { slide = true }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
