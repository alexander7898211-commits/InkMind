import SwiftUI
import PDFKit

enum Typeface: String, CaseIterable {
    case georgia = "Georgia", palatino = "Palatino", times = "Times New Roman", york = "New York"
    case avenir = "Avenir Next", verdana = "Verdana", system = "Системный"
    func font(_ size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size)
        if self == .system { return base }
        if self == .york, let descriptor = base.fontDescriptor.withDesign(.serif) {
            return UIFont(descriptor: descriptor, size: size)
        }
        let names: [Typeface: String] = [.palatino: "Palatino-Roman", .times: "TimesNewRomanPSMT",
                                        .avenir: "AvenirNext-Regular"]
        return UIFont(name: names[self] ?? rawValue, size: size) ?? base
    }
}

struct Typography: Equatable {
    let paper: Paper
    let typeface: Typeface
    let printColor: InkColor
    let size: Double
    let spacing: Double
    let margin: Double
}

struct PageSurface: UIViewRepresentable {
    let book: Book
    let index: Int
    let initialOffset: Double
    let style: Typography
    let spread: Bool
    let selecting: Bool
    let circle: InkColor
    let tool: MarkTool?
    let pigment: Pigment
    let marks: [Annotation]
    var onMark: (Annotation, Bool) -> Void
    var onGame: (DrawnBoard) -> Void
    var onFigure: (String) -> Void
    let turns: PageTurns
    let passage: Passage?
    let requestID: UUID
    let reply: String?
    let animated: Bool
    let script: Bool
    var onSelection: (Passage) -> Void
    var onError: (String) -> Void
    var onPlace: (Int, Int, Double, NSRange) -> Void
    var onTurn: (Int) -> Void
    var onCenter: () -> Void
    var onRestore: () -> Void

    func makeUIView(context: Context) -> ReadingSurface { ReadingSurface(frame: .zero) }
    func updateUIView(_ uiView: ReadingSurface, context: Context) { uiView.configure(self) }
}

@MainActor
final class PageTurns: ObservableObject {
    weak var page: ReadingSurface?
    func turn(_ direction: Int) { page?.turn(direction) }
}

/// The same zero-padding TextKit geometry is used to break pages and paint them.
/// Offsets always refer to the unmodified UTF-16 text of this book section.
private enum Typesetter {
    static func typeset(_ text: String, _ style: Typography) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = style.spacing
        paragraph.paragraphSpacing = style.spacing * 0.6
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineBreakStrategy = []
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: style.typeface.font(style.size), .foregroundColor: style.printColor.printed(on: style.paper), .paragraphStyle: paragraph
        ])
        let source = text as NSString
        if let first = text.range(of: "\n\n"), text[..<first.lowerBound].count < 65,
           !text[..<first.lowerBound].contains("\n") {
            let title = NSMutableParagraphStyle()
            title.alignment = .center
            title.paragraphSpacing = 10
            let length = NSRange(first, in: text).location
            result.addAttributes([.font: style.typeface.font(style.size * 1.38), .paragraphStyle: title],
                                 range: NSRange(location: 0, length: length + 1))
        }
        // Keep the text indices intact while making empty lines book-sized.
        var start = 0
        while start < source.length {
            let line = source.lineRange(for: NSRange(location: start, length: 0))
            if line.length == 1 && source.character(at: start) == 10 {
                result.addAttributes([.font: UIFont.systemFont(ofSize: 3),
                                      .paragraphStyle: NSParagraphStyle.default], range: line)
            }
            start = NSMaxRange(line)
        }
        return result
    }

    static func pages(_ attributed: NSAttributedString, size: CGSize) -> [NSRange] {
        let storage = NSTextStorage(attributedString: attributed)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var pages: [NSRange] = []
        var start = 0
        while start < storage.length {
            let column = NSTextContainer(size: size)
            column.lineFragmentPadding = 0
            layout.addTextContainer(column)
            let glyphs = layout.glyphRange(for: column)
            let range = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let end = NSMaxRange(range)
            guard glyphs.length > 0, end > start else {
                // Very short split-screen view. Leave this leaf scrollable.
                pages.append(NSRange(location: start, length: storage.length - start))
                break
            }
            pages.append(NSRange(location: start, length: end - start))
            start = end
        }
        return pages
    }
}

private final class Leaf: UIScrollView {
    let sheet = InkSheet(frame: .zero)
    private(set) var source = NSAttributedString(string: "")
    private(set) var span = NSRange(location: 0, length: 0)
    private var padding: CGFloat = 0
    private var replacement: String?
    private var offsetY: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        addSubview(sheet)
        sheet.isAccessibilityElement = true
        sheet.accessibilityTraits = .staticText
    }
    required init?(coder: NSCoder) { fatalError() }

    func display(_ story: NSAttributedString, span: NSRange, padding: CGFloat) {
        self.span = span
        self.padding = padding
        source = story.attributedSubstring(from: span)
        offsetY = 0
        restore()
    }

    func restore() {
        replacement = nil
        sheet.show(source, range: NSRange(location: 0, length: 0), phase: .still)
        fit(source)
        setContentOffset(CGPoint(x: 0, y: offsetY), animated: false)
    }

    private func fit(_ text: NSAttributedString) {
        let width = max(1, bounds.width - 2 * padding)
        let height = sheet.measure(width)
        sheet.frame = CGRect(x: padding, y: 14, width: width, height: height)
        sheet.accessibilityLabel = text.string
        contentSize = CGSize(width: bounds.width, height: height + 28)
        isScrollEnabled = contentSize.height > bounds.height + 1
    }

    func words(_ text: String, in overlay: UIView) -> [WordBox] {
        let layout = sheet.layout
        return InkSelection.words(in: text, range: span) { [self] range in
            let local = NSRange(location: range.location - span.location, length: range.length)
            let glyphs = layout.glyphRange(forCharacterRange: local, actualCharacterRange: nil)
            let box = layout.boundingRect(forGlyphRange: glyphs, in: sheet.column).offsetBy(dx: 0, dy: 4)
            return overlay.convert(box, from: sheet)
        }
    }

    func absorb(_ range: NSRange, finish: @escaping () -> Void) {
        offsetY = contentOffset.y
        let local = NSRange(location: range.location - span.location, length: range.length)
        sheet.show(source, range: local, phase: .absorb, finished: finish)
        fit(source)
    }

    func replace(_ selection: NSRange, with answer: String, config: PageSurface) {
        guard replacement != answer else { return }
        let local = NSRange(location: selection.location - span.location, length: selection.length)
        let page = NSMutableAttributedString(attributedString: source)
        var attributes = source.attributes(at: local.location, effectiveRange: nil)
        if config.script {
            let script = InkSheet.handwriting(size: max(23, config.style.size * 1.17))
            attributes[.font] = script[.font]
            attributes[.foregroundColor] = InkSheet.ink
        }
        let insert = NSAttributedString(string: answer, attributes: attributes)
        page.replaceCharacters(in: local, with: insert)
        let focus = NSRange(location: local.location, length: insert.length)
        let first = replacement == nil
        sheet.show(page, range: focus, phase: config.animated ? .reveal : .still,
                   extending: replacement.map { answer.hasPrefix($0) } ?? false)
        replacement = answer
        fit(page)
        if first {
            let top = sheet.focusBounds.minY + sheet.frame.minY
            let shift = min(contentSize.height - bounds.height, top - bounds.height * 0.55)
            if shift > contentOffset.y {
                setContentOffset(CGPoint(x: 0, y: shift), animated: false)
            }
        }
    }
}

final class ReadingSurface: UIView {
    private let leaves = [Leaf(frame: .zero), Leaf(frame: .zero)]
    private let gutter = UIView()
    private let pdfView = PDFView()
    private let pdfInk = PDFInsertion()
    private let overlay = InkOverlay()
    private let marginalia = Marginalia()
    private let pageTap = UITapGestureRecognizer()
    private let message = UILabel()
    private var config: PageSurface?
    private var section = NSAttributedString(string: "")
    private var spans = [NSRange]()
    private var first = 0
    private var columns = 1
    private var position: Double = 0
    private var lastSize: CGSize = .zero
    private var needsPages = true
    private var currentID: UUID?
    private var absorbed = false
    private var answerLeaf: Leaf?
    private var canShow = true
    private var strokes = [(id: UUID, path: [CGPoint])]()
    private var strokeTime: TimeInterval = 0

    private func record(_ mark: Annotation, path: [CGPoint], config: PageSurface) {
        let now = ProcessInfo.processInfo.systemUptime
        if now - strokeTime > 5 || !mark.tool.freehand { strokes.removeAll() }
        strokeTime = now
        if mark.tool.freehand && path.count > 1 {
            strokes.append((mark.id, path))
            strokes = Array(strokes.suffix(4))
            let paths = strokes.map(\.path)
            if let frame = GridRules.board(paths) {
                config.onGame(DrawnBoard(frame: frame, strokes: paths, ids: strokes.dropLast().map(\.id)))
                strokes.removeAll()
                return
            }
        }
        config.onMark(mark, false)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true
        pdfView.autoScales = true
        pdfView.displayMode = .singlePage
        pdfView.displayBox = .cropBox
        message.textAlignment = .center
        message.numberOfLines = 0
        message.isHidden = true
        leaves.forEach { addSubview($0) }
        [gutter, pdfView, pdfInk, message, marginalia, overlay].forEach { addSubview($0) }
        overlay.completed = { [weak self] path in self?.select(path) }
        marginalia.isUserInteractionEnabled = false
        marginalia.backgroundColor = .clear
        pageTap.addTarget(self, action: #selector(tapped(_:)))
        pageTap.cancelsTouchesInView = false
        addGestureRecognizer(pageTap)
        NotificationCenter.default.addObserver(self, selector: #selector(repaint), name: .PDFViewScaleChanged, object: pdfView)
        NotificationCenter.default.addObserver(self, selector: #selector(repaint), name: .PDFViewVisiblePagesChanged, object: pdfView)
        for leaf in leaves {
            for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
                let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
                swipe.direction = direction
                leaf.addGestureRecognizer(swipe)
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard let config else { return }
        if config.passage != nil { config.onRestore(); return }
        if let mark = marginalia.hit([gesture.location(in: self)]), mark.tool == .note {
            config.onMark(mark, false)
            return
        }
        guard !config.selecting, !config.book.isPDF else { return }
        let location = gesture.location(in: self)
        if let leaf = leaves.first(where: { !$0.isHidden && $0.frame.contains(location) }),
           leaf.source.string.contains("⟦"),
           let hit = leaf.words(section.string, in: overlay).first(where: { $0.rect.insetBy(dx: -8, dy: -3).contains(location) }) {
            let text = section.string as NSString
            let line = text.substring(with: text.lineRange(for: hit.range)).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("⟦") && line.hasSuffix("⟧") {
                config.onFigure(String(line.dropFirst().dropLast()))
                return
            }
        }
        let x = gesture.location(in: self).x / bounds.width
        if x < 0.28 { turn(-1) }
        else if x > 0.72 { turn(1) }
        else { config.onCenter() }
    }

    @objc private func swiped(_ sender: UISwipeGestureRecognizer) {
        turn(sender.direction == .left ? 1 : -1)
    }

    func turn(_ direction: Int) {
        guard let config, config.passage == nil else { return }
        let target = first + columns * direction
        guard !config.book.isPDF, spans.indices.contains(target) else {
            config.onTurn(direction)
            return
        }
        first = target
        position = Double(spans[first].location) / Double(max(1, section.length))
        showLeaves()
    }

    func configure(_ next: PageSurface) {
        let changed = config?.index != next.index || config?.book.id != next.book.id
        if changed || config?.style != next.style || config?.spread != next.spread {
            needsPages = true
            if changed { position = next.initialOffset }
            canShow = true
            if next.book.isPDF {
                pdfView.backgroundColor = next.style.paper.background
                if pdfView.document?.documentURL != next.book.pdf {
                    pdfView.document = PDFDocument(url: next.book.pdf)
                }
                canShow = pdfView.document?.page(at: next.index) != nil
            } else if let text = try? String(contentsOf: next.book.section(next.index), encoding: .utf8) {
                section = Typesetter.typeset(text, next.style)
                canShow = section.length > 0
            } else { canShow = false }
        }
        if config?.tool != next.tool { strokes.removeAll() }
        if config?.animated != next.animated || config?.script != next.script { clearInk() }
        let redraw = config?.marks != next.marks || config?.passage?.id != next.passage?.id
        config = next
        next.turns.page = self
        overlay.isHidden = (!next.selecting && next.tool == nil) || next.passage != nil || !canShow
        pageTap.isEnabled = overlay.isHidden
        overlay.marking = next.tool != nil
        overlay.setInk(next.tool == nil ? next.circle.dye
                       : next.pigment.color(!next.book.isPDF && next.style.paper == .night))
        marginalia.isHidden = next.passage != nil
        if redraw && !needsPages { repaint() }
        if needsPages { setNeedsLayout() } else { showInk() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let config, bounds.width > 40, bounds.height > 55 else { return }
        guard lastSize != bounds.size || needsPages else { return }
        needsPages = false
        lastSize = bounds.size
        clearInk()
        overlay.frame = bounds
        marginalia.frame = bounds
        message.frame = bounds.insetBy(dx: 22, dy: 10)
        message.text = BookError.missing.localizedDescription
        message.textColor = config.style.paper.ink
        message.isHidden = canShow
        pdfView.frame = bounds
        pdfView.isHidden = !config.book.isPDF || !canShow
        leaves.forEach { $0.isHidden = true }
        gutter.isHidden = true
        guard canShow else { return }
        if config.book.isPDF {
            pdfView.autoScales = true
            if let page = pdfView.document?.page(at: config.index) { pdfView.go(to: page) }
            repaint()
        } else {
            columns = config.spread && bounds.width >= 880 && bounds.width > bounds.height ? 2 : 1
            let width = floor(bounds.width / CGFloat(columns))
            let padding = margins(width, config.style)
            let size = CGSize(width: width - 2 * padding, height: max(1, bounds.height - 38))
            spans = Typesetter.pages(section, size: size)
            let anchor = Int((position * Double(section.length)).rounded())
            let page = spans.lastIndex(where: { $0.location <= anchor }) ?? 0
            first = page - page % columns
            gutter.frame = CGRect(x: width, y: 16, width: 0.5, height: bounds.height - 32)
            gutter.backgroundColor = config.style.paper.ink.withAlphaComponent(0.18)
            gutter.isHidden = columns == 1
            showLeaves()
        }
        showInk()
    }

    private func margins(_ width: CGFloat, _ style: Typography) -> CGFloat {
        let preferred = columns == 2 ? style.margin * 0.72 : style.margin
        return max((width - 694) / 2, min(width / 5, preferred))
    }

    private func showLeaves() {
        guard let config else { return }
        strokes.removeAll()
        let width = floor(bounds.width / CGFloat(columns))
        for (i, leaf) in leaves.enumerated() {
            leaf.isHidden = i >= columns || !spans.indices.contains(first + i)
            guard !leaf.isHidden else { continue }
            leaf.frame = CGRect(x: CGFloat(i) * width, y: 0, width: width, height: bounds.height)
            leaf.display(section, span: spans[first + i], padding: margins(width, config.style))
        }
        repaint()
        let page = first / columns + 1
        let count = (spans.count + columns - 1) / columns
        let saved = position
        guard spans.indices.contains(first) else { return }
        let visible = NSUnionRange(spans[first], spans[min(first + columns - 1, spans.count - 1)])
        DispatchQueue.main.async { [weak self] in
            guard self?.config?.index == config.index else { return }
            config.onPlace(page, count, saved, visible)
        }
    }

    private func clearInk() {
        if let answerLeaf { answerLeaf.restore() }
        answerLeaf = nil
        pdfInk.reset()
        currentID = nil
        absorbed = false
    }

    private func showInk() {
        guard let config, canShow else { return }
        guard let passage = config.passage else {
            if currentID != nil { clearInk() }
            return
        }
        let id = config.requestID
        if currentID != id {
            clearInk()
            currentID = id
            let finish: () -> Void = { [weak self] in
                guard let self, self.currentID == id else { return }
                self.absorbed = true
                self.showInk()
            }
            if config.book.isPDF {
                pdfInk.prepare(pdfView, index: config.index, span: passage.range, animated: config.animated, finish: finish)
            } else {
                answerLeaf = leaves.first { !$0.isHidden && NSIntersectionRange($0.span, passage.range) == passage.range }
                if let answerLeaf, config.animated {
                    answerLeaf.absorb(passage.range, finish: finish)
                } else if answerLeaf == nil {
                    DispatchQueue.main.async { [weak self] in
                        if self?.currentID == id { config.onRestore() }
                    }
                    return
                }
            }
            if !config.animated { absorbed = true }
        }
        guard absorbed, let answer = config.reply else { return }
        if config.book.isPDF { pdfInk.write(answer, config: config) }
        else { answerLeaf?.replace(passage.range, with: answer, config: config) }
    }

    @objc private func repaint() {
        guard let config, config.passage == nil else { return }
        let marks = config.marks
        var boxes: [WordBox] = []
        var converter: ((CGPoint) -> CGPoint)?
        if !marks.isEmpty {
            if config.book.isPDF, let page = pdfView.document?.page(at: config.index) {
                converter = { [weak self] point in self?.pdfView.convert(point, from: page) ?? point }
                if let string = page.string, page.numberOfCharacters < 60000 {
                    let range = NSRange(location: 0, length: min((string as NSString).length, page.numberOfCharacters))
                    boxes = InkSelection.words(in: string, range: range) { [self] span in
                        guard marks.contains(where: { NSIntersectionRange($0.range, span).length > 0 }),
                              let selected = page.selection(for: span) else { return nil }
                        return pdfView.convert(selected.bounds(for: page), from: page)
                    }
                }
            } else {
                for leaf in leaves where !leaf.isHidden { boxes += leaf.words(section.string, in: overlay) }
            }
        }
        marginalia.render(marks, boxes: boxes, night: !config.book.isPDF && config.style.paper == .night, pdfPoint: converter)
    }

    private func select(_ path: [CGPoint]) {
        guard let config, config.passage == nil, let start = path.first else { return }
        if let tool = config.tool {
            if tool == .erase {
                if let hit = marginalia.hit(path) { config.onMark(hit, true) }
                return
            }
            if tool == .note, let hit = marginalia.hit(path), hit.tool == .note {
                config.onMark(hit, false)
                return
            }
            if tool.freehand && config.book.isPDF, let page = pdfView.document?.page(at: config.index) {
                let mark = Annotation(section: config.index, range: NSRange(location: 0, length: 0),
                                      quote: "Рисунок", tool: tool, pigment: config.pigment,
                                      points: path.map { pdfView.convert($0, to: page) })
                record(mark, path: path, config: config)
                return
            }
        }
        do {
            let text: String
            let boxes: [WordBox]
            if config.book.isPDF {
                guard let document = pdfView.document, document.allowsCopying,
                      let page = document.page(at: config.index),
                      let string = page.string, !string.isEmpty else { throw BookError.noText }
                text = string
                let length = min(page.numberOfCharacters, (string as NSString).length)
                guard length < 60000 else { throw BookError.tooLarge }
                boxes = InkSelection.words(in: text, range: NSRange(location: 0, length: length)) { [self] range in
                    guard let selection = page.selection(for: range) else { return nil }
                    let rect = pdfView.convert(selection.bounds(for: page), from: page)
                    return overlay.convert(rect, from: pdfView)
                }
            } else {
                guard let leaf = leaves.first(where: { !$0.isHidden && $0.frame.contains(start) }) else {
                    throw SelectionError.missed
                }
                text = section.string
                boxes = leaf.words(text, in: overlay)
            }
            guard let tool = config.tool else {
                config.onSelection(try InkSelection.select(path: path, words: boxes, text: text))
                return
            }
            func nearest(_ p: CGPoint) -> WordBox? {
                func distance(_ box: WordBox) -> CGFloat {
                    let r = box.rect
                    return hypot(max(0, r.minX - p.x, p.x - r.maxX), abs(r.midY - p.y))
                }
                return boxes.min { distance($0) < distance($1) }
            }
            guard let word = nearest(start), let last = nearest(path.last ?? start) else { throw SelectionError.missed }
            let range: NSRange
            if tool.freehand { range = word.range }
            else if let hit = try? InkSelection.select(path: path, words: boxes, text: text) {
                range = hit.range
            } else { range = NSUnionRange(word.range, last.range) }
            var mark = Annotation(section: config.index, range: range,
                                  quote: String((text as NSString).substring(with: range).prefix(180)),
                                  tool: tool, pigment: config.pigment)
            if tool.freehand {
                mark.points = path.map { CGPoint(x: ($0.x - word.rect.minX) / word.rect.height,
                                                 y: ($0.y - word.rect.minY) / word.rect.height) }
            }
            record(mark, path: path, config: config)
        } catch { config.onError(error.localizedDescription) }
    }
}

private final class InkOverlay: UIView {
    func setInk(_ color: UIColor) { ink.strokeColor = color.withAlphaComponent(0.76).cgColor }
    var marking = false { didSet { tap?.numberOfTapsRequired = marking ? 1 : 2 } }
    private var tap: UITapGestureRecognizer?
    var completed: (([CGPoint]) -> Void)?
    private let ink = CAShapeLayer()
    private var points: [CGPoint] = []
    private var path = UIBezierPath()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
        backgroundColor = .clear
        ink.strokeColor = UIColor.darkGray.cgColor
        ink.fillColor = UIColor.clear.cgColor
        ink.lineWidth = 2.4
        ink.lineJoin = .round
        ink.lineCap = .round
        layer.addSublayer(ink)
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        self.tap = tap
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(trackStroke(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func doubleTap(_ tap: UITapGestureRecognizer) { completed?([tap.location(in: self)]) }

    @objc private func trackStroke(_ pan: UIPanGestureRecognizer) {
        let point = pan.location(in: self)
        switch pan.state {
        case .began:
            let delta = pan.translation(in: self)
            let start = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
            points = [start, point]
            path = UIBezierPath()
            path.move(to: start)
            path.addLine(to: point)
            ink.path = path.cgPath
        case .changed:
            if points.count < 1500 {
                points.append(point)
                path.addLine(to: point)
                ink.path = path.cgPath
            }
        case .ended:
            ink.path = nil
            points.append(point)
            completed?(points)
            points = []
        default:
            ink.path = nil
            points = []
        }
    }
}
