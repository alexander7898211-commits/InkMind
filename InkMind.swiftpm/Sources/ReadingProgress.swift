import SwiftUI
import PDFKit

enum ReadingDates {
    static func key(_ date: Date) -> String {
        ReadingLife.key(date)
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
    let stopLine: ReadingStop
    private let book: Book
    private let writable: Bool
    private var start: TimeInterval?
    private var savedTime: TimeInterval?
    private var paceEligible = true
    private var newSession = true
    private var lastPause: TimeInterval?
    private var dirty = false
    private var lastWrite = 0.0
    private let usage = PerformanceCheck()
    func sampleUsage() { usage.sample() }
    func foreground(_ active: Bool) {
        if active { usage.begin() } else { usage.end() }
    }
    private var signature = ""
    private var calculation: Task<Void, Never>?

    init(book: Book) {
        self.book = book
        stopLine = ReadingStop(key:book.positionKey, position:book.position, pdf:book.isPDF)
        let stored = book.record()
        writable = stored != nil
        record = stored ?? ReadingRecord()
    }

    func measure(size: CGSize, columns: Int, style: Typography) {
        let key = book.isPDF ? "pdf" : "\(size)-\(columns)-\(style.size)-\(style.spacing)-\(style.tracking)-\(style.typeface)-eink:\(InkMode.active)-pictures:\(style.inlinePictures)"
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
                let slot = current.isPDF || size.width > size.height || columns == 2 ? "wide" : "tall"
                let cache = current.folder.appendingPathComponent("layout-\(slot)-v3.plist")
                if let data = try? Data(contentsOf:cache), let hit = try? PropertyListDecoder().decode(PageMap.self,from:data),
                   hit.signature == key, hit.partCount == current.count, hit.count > 0 { return hit }
                var result = PageMap()
                result.signature = key
                var headings = Set<String>()
                var flow:[Int:[FlowSpan]]?
                var pictures = Set<Int>()
                if current.isPDF, let doc = PDFDocument(url:current.pdf) {
                    result.chapters = Chapter.outline(doc)
                } else if let bytes = try? Data(contentsOf:current.media),
                          let media = try? JSONDecoder().decode(BookMedia.self,from:bytes) {
                    headings = Set(media.headings)
                    flow=media.flow
                    pictures=Set(media.pictures)
                }
                var valid = true
                for n in 0..<current.count {
                    if Task.isCancelled { break }
                    if current.isPDF {
                        result.add(section: n, ranges: [NSRange(location: 0, length: 1)], length: 1)
                        continue
                    }
                    autoreleasepool {
                        let s = (try? String(contentsOf: current.section(n), encoding: .utf8)) ?? ""
                        if s.isEmpty { valid = false }
                        result.chapters += Chapter.scan(s,section:n,headings:headings)
                        let plain = Typesetter.typeset(s, style,flow:flow?[n])
                        let text = style.inlinePictures ?
                            InlinePictures.layout(plain,book:current,pictures:pictures,page:size) : plain
                        let spans = Typesetter.pages(text, size: size)
                        var ranges = [NSRange]()
                        for i in stride(from: 0, to: spans.count, by: max(1,columns)) {
                            let end = min(i + columns - 1, spans.count - 1)
                            ranges.append(NSUnionRange(spans[i], spans[end]))
                        }
                        result.add(section: n, ranges: ranges, length: text.length, leaves: spans.count)
                    }
                }
                result.chapters = Chapter.finish(result.chapters,count:current.count,pdf:current.isPDF)
                if valid && !Task.isCancelled, let data = try? PropertyListEncoder().encode(result) {
                    try? data.write(to:cache,options:[.atomic,.completeFileProtection])
                }
                return result
            }
            let pages = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            if !Task.isCancelled, self?.signature == key { self?.map = pages }
        }
    }

    func active(_ flag: Bool) {
        stopLine.reading(flag, pace: record.samples >= 2 ? record.secondsPerUnit : nil)
        if flag {
            if start == nil {
                let now = ProcessInfo.processInfo.systemUptime
                if let lastPause, now - lastPause > 180 { newSession = true }
                start = now
                savedTime = now
            }
        } else {
            guard start != nil else { return }
            checkpoint(force:true)
            lastPause = ProcessInfo.processInfo.systemUptime
            start = nil
            savedTime = nil
            paceEligible = false
        }
    }

    func checkpoint(force: Bool = false, sample: PageSample? = nil) {
        guard let start, let last = savedTime else { return }
        if sample == nil { stopLine.save(pace: record.samples >= 2 ? record.secondsPerUnit : nil) }
        let now = ProcessInfo.processInfo.systemUptime
        let date = Date()
        // Drop brief flick-throughs. Never credit more than 3 minutes
        // without a page turn or other activity.
        let counted = min(start + 180,now) - last
        if counted > 0 && now - start >= 3 {
            var copy = record
            let day = Calendar.current.startOfDay(for:date)
            let today = min(counted, max(0,date.timeIntervalSince(day)))
            let activity = ReadingActivity.shared
            if today < counted {
                let yesterday = day.addingTimeInterval(-1)
                copy.recordTime(counted-today,day:ReadingDates.key(yesterday))
                activity.record(yesterday,seconds:counted-today,sample:nil,session:newSession)
                newSession = false
            }
            copy.recordTime(today,day:ReadingDates.key(date))
            activity.record(date,seconds:today,sample:sample,session:newSession)
            newSession = false
            if let sample, Double(sample.units) >= map.averageLeaf * 0.18 {
                copy.pace(units:sample.units,duration:now-start,forward:true)
            }
            record = copy
            savedTime = now
            dirty = true
            usage.sample()
        }
        if force || now - lastWrite >= 50 {
            persist()
            lastWrite = now
        }
    }

    func moved(sample: PageSample, forward: Bool) {
        guard let start else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let duration = now - start
        let measured = paceEligible && forward && (3...180).contains(duration) && sample.pages > 0
        checkpoint(sample:measured ? sample : nil)
        if duration > 180 { newSession = true }
        paceEligible = true
        self.start = now
        savedTime = now
    }

    func stop() {
        active(false)
        usage.end()
        persist()
        calculation?.cancel()
        signature = ""
    }

    private func persist() {
        ReadingActivity.shared.flush()
        guard dirty else { return }
        guard writable else { storageWarning = "Не удалось открыть журнал чтения."; return }
        do {
            try JSONEncoder().encode(record).write(to: book.recordFile, options: [.atomic, .completeFileProtection])
            dirty = false
        } catch { storageWarning = error.localizedDescription }
    }
}

struct PageRail: View {
    let count: Int
    let current: Int
    let bookmarks: [(Int, Color, String)]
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
                    for (n,color,_) in bookmarks {
                        let dx = x(n,width:w)
                        rule(CGPoint(x:dx,y:center-12),CGPoint(x:dx,y:center+7),color,3.8)
                    }
                    let r = CGRect(x:pointer-6,y:center-6,width:12,height:12)
                    ctx.fill(Path(ellipseIn:r), with:.color(paper.print))
                    ctx.stroke(Path(ellipseIn:r), with:.color(paper.color), lineWidth:1.6)
                }
                if preview != nil, let label=bookmarks.first(where:{$0.0==selected}) {
                    Label(label.2,systemImage:"bookmark.fill").font(.subheadline.bold()).lineLimit(1)
                        .padding(.horizontal,15).padding(.vertical,9)
                        .foregroundStyle(label.1).background(paper.color,in:RoundedRectangle(cornerRadius:7))
                        .overlay(RoundedRectangle(cornerRadius:7).stroke(label.1.opacity(0.6)))
                        .frame(maxWidth:min(320,w)).position(x:w/2,y:focused ? -90 : -53)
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
                if InkMode.active {
                    ZStack {
                        PaperStock(paper:.light).opacity(0.55)
                        Rectangle().fill(.black.opacity(0.12))
                        Canvas { context, size in
                            var seed: UInt32 = 889
                            for row in 0..<95 {
                                seed = seed &* 1664525 &+ 1013904223
                                let ratio = CGFloat((seed >> 24) & 255) / 255
                                let length = size.width * (0.03 + 0.18 * ratio)
                                let y = CGFloat(row) * size.height / 95
                                let x = direction > 0 ? size.width - length : 0
                                let box = CGRect(x: x, y: y, width: length, height: size.height/95 + 0.3)
                                context.fill(Path(box), with: .color(.black.opacity(0.16 * Double(1 - ratio))))
                            }
                        }
                    }.opacity(slide ? 0 : 1)
                } else {
                    LinearGradient(colors:[.black.opacity(0.19),.clear],
                        startPoint:direction > 0 ? .trailing : .leading,endPoint:direction > 0 ? .leading : .trailing)
                        .frame(width:min(146,w*0.19))
                        .frame(maxWidth:.infinity,alignment:direction > 0 ? .trailing : .leading)
                        .opacity(slide ? 0 : 1)
                }
            }.clipped().onAppear {
                withAnimation(.easeOut(duration: 0.32)) { slide = true }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
