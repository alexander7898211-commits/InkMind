import SwiftUI
import UIKit
import CoreText

struct InkAnswer: View {
    let prompt: String
    let answer: String?
    @AppStorage("inkAnimation") private var animate = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var absorbed = false
    @State private var settledText: String?
    @State private var skipped = false

    var body: some View {
        let useInk = animate && !voiceOver
        let instant = reduceMotion || skipped
        VStack(alignment: .leading, spacing: 5) {
            if useInk {
                if !instant && !absorbed {
                    FlowingText(string: prompt, phase: .absorb) { absorbed = true }
                        .accessibilityHidden(true)
                } else if let answer {
                    FlowingText(string: answer, phase: instant ? .still : .reveal) {
                        settledText = answer
                    }
                    .accessibilityLabel(answer)
                }
                if answer != nil && settledText != answer && !instant {
                    Button("Показать сразу") { skipped = true }
                        .buttonStyle(.borderless).font(.caption.bold())
                }
            } else if let answer {
                Text(answer).lineSpacing(5).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct FlowingText: UIViewRepresentable {
    let string: String
    let phase: InkPlayback.Phase
    let finished: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    func makeUIView(context: Context) -> InkSheet { InkSheet(frame: .zero) }

    func updateUIView(_ view: InkSheet, context: Context) {
        view.load(string, size: textSize, phase: phase, finished: finished)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: InkSheet, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 1, width.isFinite else { return nil }
        uiView.load(string, size: textSize, phase: phase, finished: finished)
        return CGSize(width: width, height: uiView.measure(width))
    }

    static func dismantleUIView(_ uiView: InkSheet, coordinator: ()) {
        uiView.stop()
    }
}

final class InkSheet: UIView {
    private static let registered: Void = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        let url = bundle.url(forResource: "MarckScript-Regular", withExtension: "ttf")
            ?? bundle.url(forResource: "MarckScript-Regular", withExtension: "ttf", subdirectory: "Resources")
        if let file = url {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
    }()
    static var ink:UIColor {InkColor.seal.dye}

    private let storage = NSTextStorage()
    let layout = NSLayoutManager()
    let column = NSTextContainer(size: .zero)
    private var sizeCategory: DynamicTypeSize?
    private var hand = false
    private var rows = 0
    private var runs = [(NSRange, CGPoint)]()
    private var width: CGFloat = 0
    private var fullHeight: CGFloat = 0
    private var inkMask: InkMask?
    private var previousMask: InkMask?
    private var previousFraction = 0.0
    private var focus = NSRange(location: 0, length: 0)
    private var tone = InkSheet.ink
    private var plateRect = CGRect.zero
    private var prefixLength = 0
    private var attemptedMask = false
    private var reversingStream = false
    private var playback = InkPlayback(.still)
    private var onFinish: (() -> Void)?
    private var displayLink: CADisplayLink?

    // The run loop retains the link. Keep its target from retaining the view.
    @MainActor private final class FrameTarget: NSObject {
        weak var sheet: InkSheet?
        @objc func advance(_ link: CADisplayLink) {
            guard let sheet else { link.invalidate(); return }
            sheet.nextFrame(link.timestamp)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        column.lineFragmentPadding = 0
        layout.addTextContainer(column)
        storage.addLayoutManager(layout)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else { startIfNeeded() }
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func startIfNeeded() {
        guard window != nil, displayLink == nil, !playback.finished else { return }
        let target = FrameTarget()
        target.sheet = self
        let link = CADisplayLink(target: target, selector: #selector(FrameTarget.advance(_:)))
        link.preferredFramesPerSecond = InkMode.active ? 10 : 30
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func nextFrame(_ timestamp: Double) {
        guard !bounds.isEmpty, window != nil, window?.windowScene?.activationState != .background else { return }
        playback.tick(timestamp)
        setNeedsDisplay()
        if playback.finished {
            stop()
            let callback = onFinish
            onFinish = nil
            callback?()
        }
    }

    @discardableResult
    func withdraw() -> Double {
        var amount = playback.fraction
        if prefixLength > 0 {
            if !attemptedMask && width > 0 && fullHeight > 0 {
                let glyphs = layout.glyphRange(forCharacterRange:focus,actualCharacterRange:nil)
                inkMask = prepareMask(glyphs)
                previousMask = nil
                attemptedMask = true
            }
            if let mask = inkMask {
                inkMask = mask.withdrawal(at:amount)
                reversingStream = true
            }
            prefixLength = 0
            amount = 1
        }
        onFinish = nil
        playback = InkPlayback(.absorb, from: amount)
        startIfNeeded()
        return amount
    }

    func load(_ string: String, size: DynamicTypeSize, phase: InkPlayback.Phase, finished: @escaping () -> Void) {
        guard string != storage.string || size != sizeCategory || phase != playback.phase else { return }
        sizeCategory = size
        let text = NSAttributedString(string: string, attributes: Self.handwriting(size: 26))
        show(text, range: NSRange(location: 0, length: text.length), phase: phase, finished: finished)
    }

    static func penFont(_ size:CGFloat)->UIFont {
        _ = registered
        return UIFont(name:"MarckScript-Regular",size:size)
            ?? UIFont(name:"Palatino-Italic",size:size*0.86) ?? .italicSystemFont(ofSize:size)
    }
    static func handwriting(size: CGFloat) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 7
        paragraph.lineBreakStrategy = []
        let face=penFont(size)
        return [.font: UIFontMetrics(forTextStyle: .body).scaledFont(for: face),
                .foregroundColor: ink, .paragraphStyle: paragraph]
    }

    /// The page and the answer share one TextKit layout. Only the changing glyphs
    /// take part in the mask. The book on disk is never edited.
    func show(_ text: NSAttributedString, range: NSRange, phase: InkPlayback.Phase,
              extending: Bool = false, finished: (() -> Void)? = nil) {
        reversingStream = false
        if extending && phase == .reveal && playback.phase == .reveal {
            if let inkMask {
                previousMask = inkMask
                previousFraction = playback.fraction
            }
            prefixLength = min(focus.length, range.length)
        } else {
            previousMask = nil
            prefixLength = 0
        }
        focus = range
        if range.length > 0 {
            tone = text.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? UIColor ?? Self.ink
        }
        hand = range.length > 0 && tone.isEqual(Self.ink) && range.length == text.length
        playback = InkPlayback(phase, length: hand ? range.length : 0)
        onFinish = phase == .still ? nil : finished
        storage.setAttributedString(text)
        width = 0
        inkMask = nil
        attemptedMask = false
        invalidateIntrinsicContentSize()
        setNeedsDisplay()
        if phase == .still { stop() } else { startIfNeeded() }
    }

    var focusBounds: CGRect {
        guard focus.length > 0, width > 0 else { return .zero }
        let span = layout.glyphRange(forCharacterRange: focus, actualCharacterRange: nil)
        return layout.boundingRect(forGlyphRange: span, in: column).offsetBy(dx: 0, dy: 4)
    }

    func measure(_ requestedWidth: CGFloat) -> CGFloat {
        if requestedWidth != width {
            width = requestedWidth
            column.lineFragmentPadding = hand ? 12 : 0
            column.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            layout.ensureLayout(for: column)
            fullHeight = ceil(layout.usedRect(for: column).height) + (hand ? 18 : 8)
            if hand { placeWords() }
            inkMask = nil
            attemptedMask = false
        }
        return fullHeight
    }

    private let origin = CGPoint(x: 0, y: 4)

    // Vary the baseline as a continuous curve, keeping joined letters together.
    // These offsets are used for both the emerging ink and the final text.
    private func placeWords() {
        runs.removeAll(keepingCapacity: true)
        rows = 0
        let text = storage.string as NSString
        let all = layout.glyphRange(for: column)
        layout.enumerateLineFragments(forGlyphRange: all) { [self] _, _, _, line, _ in
            let row = CGFloat(rows)
            rows += 1
            let characters = layout.characterRange(forGlyphRange: line, actualGlyphRange: nil)
            var cursor = characters.location
            while cursor < NSMaxRange(characters) {
                let start = cursor
                while cursor < NSMaxRange(characters) {
                    let unit = text.character(at: cursor)
                    cursor += 1
                    if unit == 32 || unit == 10 { break }
                }
                let span = NSRange(location: start, length: cursor - start)
                let glyphs = layout.glyphRange(forCharacterRange: span, actualCharacterRange: nil)
                let box = layout.boundingRect(forGlyphRange: glyphs, in: column)
                guard !box.isInfinite, !box.isNull else { continue }
                let u = box.midX / max(1, width)
                let slope = (u - 0.5) * (4.4 * cos(row * 2.45) - 2.4)
                let drift = 1.35 * sin(u * 5.3 + row * 1.7) + 0.43 * sin(CGFloat(start) * 1.8)
                let dx = 5.5 * sin(row * 2.1 + 0.35) + 0.67 * cos(CGFloat(start) * 0.5)
                runs.append((glyphs, CGPoint(x: dx, y: 8 + slope + drift)))
            }
        }
    }

    private func lettering(_ range: NSRange) {
        if hand {
            for (glyphs, offset) in runs {
                let visible = NSIntersectionRange(glyphs, range)
                if visible.length > 0 { layout.drawGlyphs(forGlyphRange: visible, at: offset) }
            }
        } else { layout.drawGlyphs(forGlyphRange: range, at: origin) }
    }

    private func prepareMask(_ glyphs: NSRange) -> InkMask? {
        let box = hand ? CGRect(x: 0, y: 0, width: width, height: fullHeight)
                       : focusBounds.insetBy(dx: 0, dy: -4).integral
        plateRect = CGRect(x: 0, y: box.minY, width: width, height: box.height)
        let pixels = max(1, width * box.height)
        let scale = min(2, max(1, traitCollection.displayScale), sqrt(1_185_000 / pixels))
        let w = Int(ceil(width * scale)), h = Int(ceil(box.height * scale))
        guard scale >= 0.5, w > 0, h > 0, w * h <= 1_200_000 else { return nil }
        var coverage = [UInt8](repeating: 0, count: w * h)
        let valid = coverage.withUnsafeMutableBytes { bytes -> Bool in
            guard let plate = CGContext(data: bytes.baseAddress, width: w, height: h,
                    bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            plate.translateBy(x: 0, y: CGFloat(h))
            plate.scaleBy(x: CGFloat(w) / width, y: -CGFloat(h) / box.height)
            plate.translateBy(x: 0, y: -box.minY)
            UIGraphicsPushContext(plate)
            storage.addAttribute(.foregroundColor, value: UIColor.white, range: focus)
            lettering(glyphs)
            storage.addAttribute(.foregroundColor, value: tone, range: focus)
            UIGraphicsPopContext()
            return true
        }
        guard valid, coverage.contains(where: { $0 > 0 }) else { return nil }
        return InkMask(coverage: coverage, width: w, height: h,
                       continuing: previousMask, progress: previousFraction, lines: hand ? rows : 0)
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext(), bounds.width > 0 else { return }
        cg.clear(rect)
        let fraction = playback.fraction
        #if INK_CHECK && targetEnvironment(simulator)
        SimulatorCheck.frame(self, phase: playback.phase, progress: fraction)
        #endif
        _ = measure(bounds.width)
        let entire = layout.glyphRange(for: column)
        // TextKit draws run backgrounds separately from glyphs. Paint E-ink
        // footnote badges before their white numerals, at the same origin.
        if !hand && InkMode.active && entire.length > 0 {
            layout.drawBackground(forGlyphRange: entire, at: origin)
        }
        if focus.length > 0 && traitCollection.userInterfaceStyle == .dark && tone.isEqual(Self.ink) && fraction > 0 {
            let span = layout.glyphRange(forCharacterRange: focus, actualCharacterRange: nil)
            cg.setFillColor(Paper.paper.background.withAlphaComponent(min(1, fraction * 3) * 0.87).cgColor)
            layout.enumerateEnclosingRects(forGlyphRange: span, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                           in: column) { box, _ in
                cg.fill(box.offsetBy(dx: 0, dy: 4))
            }
        }
        if (fraction >= 1 && !reversingStream) || focus.length == 0 {
            lettering(entire)
            return
        }
        let glyphs = layout.glyphRange(forCharacterRange: focus, actualCharacterRange: nil)
        if glyphs.location > 0 {
            layout.drawGlyphs(forGlyphRange: NSRange(location: 0, length: glyphs.location), at: origin)
        }
        let tail = NSMaxRange(glyphs)
        if tail < NSMaxRange(entire) {
            layout.drawGlyphs(forGlyphRange: NSRange(location: tail, length: NSMaxRange(entire) - tail), at: origin)
        }
        if fraction == 0 && prefixLength == 0 { return }
        if !attemptedMask {
            attemptedMask = true
            inkMask = prepareMask(glyphs)
            previousMask = nil
        }
        guard let mask = inkMask,
              let data = CGDataProvider(data: mask.stencil(at: fraction) as CFData),
              let image = CGImage(maskWidth: mask.width, height: mask.height, bitsPerComponent: 8,
                                  bitsPerPixel: 8, bytesPerRow: mask.width, provider: data,
                                  decode: nil, shouldInterpolate: true) else {
            let prefix = layout.glyphRange(forCharacterRange: NSRange(location: focus.location, length: prefixLength),
                                           actualCharacterRange: nil)
            if prefix.length > 0 { lettering(prefix) }
            cg.setAlpha(CGFloat(fraction))
            let start = prefixLength == 0 ? glyphs.location : NSMaxRange(prefix)
            if start < tail {
                lettering(NSRange(location: start, length: tail - start))
            }
            return
        }
        cg.saveGState()
        cg.translateBy(x: 0, y: plateRect.maxY)
        cg.scaleBy(x: 1, y: -1)
        let local = CGRect(origin: .zero, size: plateRect.size)
        cg.clip(to: local, mask: image)
        cg.setFillColor(tone.resolvedColor(with: traitCollection).cgColor)
        cg.fill(local)
        cg.restoreGState()
    }
}
