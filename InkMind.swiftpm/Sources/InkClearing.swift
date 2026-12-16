import UIKit

/// Text and PDF pages use the same feathered clearing. The page underneath
/// stays in place, including the text below the answer and the opposite leaf.
final class InkClearing: UIView {
    private let scroll = UIScrollView()
    private let sheet = InkSheet(frame: .zero)
    private var field: ClearingField?
    private var playback = InkPlayback(.still)
    private var link: CADisplayLink?
    private var focus = CGRect.zero
    private var core = CGRect.zero
    private var dye = Paper.paper.background
    private var text: NSAttributedString?
    private var displayed: String?
    private var animate = false
    private var reversing = false
    private var delay = 0.0
    private var lastTime: Double?
    private var writingWidth: CGFloat = 0

    @MainActor private final class Relay: NSObject {
        weak var owner: InkClearing?
        @objc func advance(_ sender: CADisplayLink) {
            guard let owner else { sender.invalidate(); return }
            owner.tick(sender.timestamp)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isHidden = true
        scroll.backgroundColor = .clear
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false
        sheet.isAccessibilityElement = true
        sheet.accessibilityTraits = .staticText
        scroll.addSubview(sheet)
        addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { link?.invalidate(); link = nil }
        else { start() }
    }

    func reset() {
        link?.invalidate()
        link = nil
        playback = InkPlayback(.still)
        reversing = false
        lastTime = nil
        delay = 0
        field = nil
        text = nil
        displayed = nil
        sheet.stop()
        sheet.isHidden = true
        scroll.contentSize = .zero
        scroll.contentOffset = .zero
        core = .zero
        isHidden = true
    }

    func begin(frame: CGRect, focus: CGRect, config: PageSurface) {
        reset()
        self.frame = frame
        self.focus = focus
        animate = config.animated
        let paper = config.style.paper
        let light = config.script && paper == .night && !InkMode.active
        overrideUserInterfaceStyle = (InkMode.active || light || config.book.isPDF || paper != .night) ? .light : .dark
        if config.book.isPDF { dye = .white }
        else if light { dye = UIColor(red: 0.79, green: 0.76, blue: 0.67, alpha: 1) }
        else { dye = paper.background }
        writingWidth = min(max(40, bounds.width - 30), max(310, min(565, bounds.width * 0.78)))
        playback = InkPlayback(animate ? .absorb : .still)
        isHidden = false
        arrange(height: 145)
        start()
    }

    private func start() {
        guard window != nil, link == nil, !playback.finished else { return }
        let relay = Relay()
        relay.owner = self
        let timer = CADisplayLink(target: relay, selector: #selector(Relay.advance(_:)))
        timer.preferredFramesPerSecond = InkMode.active ? 10 : 30
        timer.add(to: .main, forMode: .common)
        link = timer
    }

    func restorePage() {
        guard animate, !isHidden, !reversing, !UIAccessibility.isReduceMotionEnabled else { reset(); return }
        let visible = 1 - playback.fraction
        reversing = true
        delay = sheet.isHidden ? 0 : sheet.withdraw() * 0.88
        playback = InkPlayback(.absorb, from: visible)
        lastTime = nil
        start()
    }

    private func tick(_ time: Double) {
        guard window != nil, window?.windowScene?.activationState != .background else { return }
        if reversing && delay > 0 {
            if let lastTime { delay -= min(0.08, max(0, time - lastTime)) }
            lastTime = time
            return
        }
        playback.tick(time)
        setNeedsDisplay()
        if playback.finished {
            link?.invalidate()
            link = nil
            if reversing { reset() } else { writeIfReady() }
        }
    }

    private func arrange(height: CGFloat) {
        let w = writingWidth
        let h = min(max(45, bounds.height - 42), max(124, height))
        let x = min(bounds.width - w - 12, max(12, focus.midX - w * 0.50))
        let y = min(bounds.height - h - 15, max(15, focus.midY - h * 0.50))
        let area = CGRect(x: x, y: y, width: w, height: h).integral
        scroll.frame = area
        let next = area.union(focus.intersection(bounds)).insetBy(dx: -4, dy: -3)
        if next != core {
            core = next
            field = ClearingField(size: bounds.size, core: core, origin: CGPoint(x: focus.midX, y: focus.midY))
            setNeedsDisplay()
        }
    }

    func receive(_ value: String?, config: PageSurface) {
        guard let value, !value.isEmpty, text?.string != value else { return }
        let size = config.book.isPDF ? 28 : min(42, max(23, config.style.size * 1.19))
        let attributes: [NSAttributedString.Key: Any] = config.script
            ? InkSheet.handwriting(size: size)
            : [.font: config.style.typeface.font(config.style.size),
               .foregroundColor: config.book.isPDF ? Paper.paper.ink : config.style.paper.ink]
        text = NSAttributedString(string: value, attributes: attributes)
        if playback.finished { writeIfReady() }
        else if let text {
            // Reserve enough paper while absorbing. No answer is drawn until
            // the entire area is clear, even for an instant cache hit.
            sheet.show(text, range: NSRange(location: 0, length: text.length), phase: .still)
            arrange(height: sheet.measure(writingWidth))
        }
    }

    private func writeIfReady() {
        guard let text, displayed != text.string else { return }
        let extending = displayed.map { text.string.hasPrefix($0) } ?? false
        let range = NSRange(location: 0, length: text.length)
        sheet.show(text, range: range, phase: animate ? .reveal : .still, extending: extending)
        let height = sheet.measure(writingWidth)
        arrange(height: height)
        sheet.frame = CGRect(x: 0, y: max(0, (scroll.bounds.height - height) / 2),
                             width: writingWidth, height: height)
        sheet.isHidden = false
        sheet.accessibilityLabel = text.string
        scroll.contentSize = CGSize(width: writingWidth, height: height)
        scroll.isScrollEnabled = height > scroll.bounds.height
        displayed = text.string
    }

    override func draw(_ rect: CGRect) {
        guard let field, let cg = UIGraphicsGetCurrentContext() else { return }
        cg.clear(rect)
        let progress = reversing ? playback.fraction : (animate ? 1 - playback.fraction : 1)
        #if INK_CHECK && targetEnvironment(simulator)
        SimulatorCheck.frame(self, phase: .absorb, progress: 1 - progress)
        #endif
        guard let data = CGDataProvider(data: field.stencil(progress) as CFData),
              let image = CGImage(maskWidth: field.width, height: field.height, bitsPerComponent: 8,
                                  bitsPerPixel: 8, bytesPerRow: field.width, provider: data,
                                  decode: nil, shouldInterpolate: true) else { return }
        cg.saveGState()
        cg.translateBy(x: 0, y: bounds.height)
        cg.scaleBy(x: 1, y: -1)
        cg.clip(to: bounds, mask: image)
        cg.setFillColor(dye.cgColor)
        cg.fill(bounds)
        cg.restoreGState()
    }
}
