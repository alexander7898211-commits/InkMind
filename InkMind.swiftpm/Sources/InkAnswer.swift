import SwiftUI
import UIKit
import CoreText

struct InkAnswer: View {
    let prompt: String
    let sentAt: Date
    let answer: String?
    @AppStorage("inkAnimation") private var animate = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var receivedAt: Date?
    @State private var settled = false
    @State private var skipped = false

    private let absorption = 0.88
    private let pause = 0.13
    private let emergence = 1.65

    var body: some View {
        let useInk = animate && !voiceOver && (answer?.count ?? 0) <= 1200
        let instant = reduceMotion || skipped
        VStack(alignment: .leading, spacing: 5) {
            if useInk {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: settled || instant)) { tick in
                    let age = max(0, tick.date.timeIntervalSince(sentAt))
                    if !instant && age < absorption {
                        FlowingText(string: prompt, progress: 1 - age / absorption)
                            .accessibilityHidden(true)
                    } else if let answer {
                        let start = max(sentAt.addingTimeInterval(absorption + pause), receivedAt ?? tick.date)
                        let t = min(1, max(0, tick.date.timeIntervalSince(start) / emergence))
                        FlowingText(string: answer, progress: instant || (settled && receivedAt != nil) ? 1 : t)
                            .accessibilityLabel(answer)
                    }
                }
                if answer != nil && !settled && !instant {
                    Button("Показать сразу") { skipped = true }
                        .buttonStyle(.borderless).font(.caption.bold())
                }
            } else if let answer {
                Text(answer).lineSpacing(5).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: answer) {
            settled = false
            let now = Date()
            receivedAt = answer == nil ? nil : now
            guard useInk && !instant else { settled = true; return }
            let remaining = max(0, sentAt.addingTimeInterval(absorption + pause).timeIntervalSince(now))
            do {
                try await Task.sleep(for: .seconds(remaining + (answer == nil ? 0 : emergence)))
                settled = true
            } catch {}
        }
    }
}

private struct FlowingText: UIViewRepresentable {
    let string: String
    let progress: Double
    @Environment(\.dynamicTypeSize) private var textSize

    func makeUIView(context: Context) -> InkSheet { InkSheet(frame: .zero) }

    func updateUIView(_ view: InkSheet, context: Context) {
        view.load(string, size: textSize)
        view.fraction = progress
        view.setNeedsDisplay()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: InkSheet, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 1, width.isFinite else { return nil }
        return CGSize(width: width, height: uiView.measure(width))
    }
}

private final class InkSheet: UIView {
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
    private static let ink = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.97, green: 0.91, blue: 0.80, alpha: 1)
            : UIColor(red: 0.17, green: 0.105, blue: 0.07, alpha: 1)
    }

    private let storage = NSTextStorage()
    private let layout = NSLayoutManager()
    private let column = NSTextContainer(size: .zero)
    private var sizeCategory: DynamicTypeSize?
    private var width: CGFloat = 0
    private var fullHeight: CGFloat = 0
    private var inkMask: InkMask?
    private var attemptedMask = false
    var fraction: Double = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        column.lineFragmentPadding = 5
        layout.addTextContainer(column)
        storage.addLayoutManager(layout)
    }

    required init?(coder: NSCoder) { fatalError() }

    func load(_ string: String, size: DynamicTypeSize) {
        guard string != storage.string || size != sizeCategory else { return }
        sizeCategory = size
        _ = Self.registered
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let face = UIFont(name: "MarckScript-Regular", size: 25)
            ?? UIFont(name: "Palatino-Italic", size: 21) ?? .italicSystemFont(ofSize: 20)
        storage.setAttributedString(NSAttributedString(string: string, attributes: [
            .font: UIFontMetrics(forTextStyle: .body).scaledFont(for: face),
            .foregroundColor: Self.ink, .paragraphStyle: paragraph
        ]))
        width = 0
        inkMask = nil
        attemptedMask = false
        invalidateIntrinsicContentSize()
    }

    func measure(_ requestedWidth: CGFloat) -> CGFloat {
        if requestedWidth != width {
            width = requestedWidth
            column.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            layout.ensureLayout(for: column)
            fullHeight = ceil(layout.usedRect(for: column).height) + 8
            inkMask = nil
            attemptedMask = false
        }
        return fullHeight
    }

    private func drawText() {
        layout.drawGlyphs(forGlyphRange: layout.glyphRange(for: column), at: CGPoint(x: 0, y: 4))
    }

    // Render one white-on-black text plate, then reuse the stroke geometry for every frame.
    private func prepareMask() -> InkMask? {
        let scale = min(2, max(1, traitCollection.displayScale))
        let w = Int(ceil(width * scale))
        let h = Int(ceil(fullHeight * scale))
        guard w > 0, h > 0, w * h <= 1_200_000 else { return nil }
        var coverage = [UInt8](repeating: 0, count: w * h)
        let valid = coverage.withUnsafeMutableBytes { bytes -> Bool in
            guard let plate = CGContext(data: bytes.baseAddress, width: w, height: h,
                    bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            plate.translateBy(x: 0, y: CGFloat(h))
            plate.scaleBy(x: scale, y: -scale)
            UIGraphicsPushContext(plate)
            let all = NSRange(location: 0, length: storage.length)
            storage.addAttribute(.foregroundColor, value: UIColor.white, range: all)
            drawText()
            storage.addAttribute(.foregroundColor, value: Self.ink, range: all)
            UIGraphicsPopContext()
            return true
        }
        guard valid, coverage.contains(where: { $0 > 0 }) else { return nil }
        return InkMask(coverage: coverage, width: w, height: h)
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext(), bounds.width > 0, fraction > 0 else { return }
        _ = measure(bounds.width)
        if fraction >= 1 {
            inkMask = nil
            attemptedMask = false
            drawText()
            return
        }
        if !attemptedMask {
            attemptedMask = true
            inkMask = prepareMask()
        }
        guard let mask = inkMask,
              let data = CGDataProvider(data: mask.stencil(at: fraction) as CFData),
              let image = CGImage(maskWidth: mask.width, height: mask.height, bitsPerComponent: 8,
                                  bitsPerPixel: 8, bytesPerRow: mask.width, provider: data,
                                  decode: nil, shouldInterpolate: true) else {
            cg.setAlpha(CGFloat(fraction))
            drawText()
            return
        }
        let area = CGRect(x: 0, y: 0, width: width, height: fullHeight)
        cg.saveGState()
        cg.translateBy(x: 0, y: fullHeight)
        cg.scaleBy(x: 1, y: -1)
        cg.clip(to: area, mask: image)
        cg.setFillColor(Self.ink.resolvedColor(with: traitCollection).cgColor)
        cg.fill(area)
        cg.restoreGState()
    }
}
