import SwiftUI
import PDFKit

enum Paper: String, CaseIterable {
    case light = "Светлая", paper = "Бумага", night = "Тёмная"
    var background: UIColor {
        switch self {
        case .light: return .white
        case .paper: return UIColor(red: 0.974, green: 0.953, blue: 0.902, alpha: 1)
        case .night: return UIColor(white: 0.095, alpha: 1)
        }
    }
    var ink: UIColor { self == .night ? UIColor(white: 0.88, alpha: 1) : UIColor(white: 0.13, alpha: 1) }
}

enum Typeface: String, CaseIterable {
    case georgia = "Georgia", palatino = "Palatino", system = "Системный"
    func font(_ size: CGFloat) -> UIFont {
        let name = self == .palatino ? "Palatino-Roman" : "Georgia"
        if self != .system, let font = UIFont(name: name, size: size) { return font }
        return UIFont.systemFont(ofSize: size)
    }
}

struct Typography: Equatable {
    let paper: Paper
    let typeface: Typeface
    let size: Double
    let spacing: Double
    let margin: Double
}

struct PageSurface: UIViewRepresentable {
    let book: Book
    let index: Int
    let initialOffset: Double
    let style: Typography
    let selecting: Bool
    var onSelection: (Passage, Bool) -> Void
    var onError: (String) -> Void
    var onScroll: (Double) -> Void
    var onTurn: (Int) -> Void

    func makeUIView(context: Context) -> ReadingSurface { ReadingSurface(frame: .zero) }
    func updateUIView(_ uiView: ReadingSurface, context: Context) { uiView.configure(self) }
}

final class ReadingSurface: UIView, UITextViewDelegate {
    private let textView = UITextView(usingTextLayoutManager: false)
    private let pdfView = PDFView()
    private let overlay = InkOverlay()
    private let message = UILabel()
    private var config: PageSurface?
    private var position: Double = 0
    private var restore = true
    private var lastSize: CGSize = .zero
    private var displaying = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        textView.isEditable = false
        textView.isSelectable = false
        textView.contentInsetAdjustmentBehavior = .never
        textView.delegate = self
        textView.textContainer.lineFragmentPadding = 0
        pdfView.autoScales = true
        pdfView.displayMode = .singlePage
        pdfView.displayBox = .cropBox
        message.textAlignment = .center
        message.numberOfLines = 0
        message.isHidden = true
        [textView, pdfView, message, overlay].forEach { addSubview($0) }
        overlay.completed = { [weak self] path in self?.select(path) }
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            textView.addGestureRecognizer(swipe)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func swiped(_ sender: UISwipeGestureRecognizer) {
        config?.onTurn(sender.direction == .left ? 1 : -1)
    }

    func configure(_ next: PageSurface) {
        let pageChanged = config?.index != next.index || config?.book.id != next.book.id
        let styleChanged = config?.style != next.style
        config = next
        overlay.isHidden = !next.selecting
        guard pageChanged || styleChanged else { return }
        displaying = true
        defer { displaying = false }
        let style = next.style
        backgroundColor = style.paper.background
        message.textColor = style.paper.ink
        message.isHidden = true
        textView.isHidden = next.book.isPDF
        pdfView.isHidden = !next.book.isPDF
        if next.book.isPDF {
            pdfView.backgroundColor = style.paper.background
            if pdfView.document?.documentURL != next.book.pdf {
                pdfView.document = PDFDocument(url: next.book.pdf)
            }
            if let page = pdfView.document?.page(at: next.index) {
                pdfView.go(to: page)
                pdfView.autoScales = true
            } else { failed() }
        } else {
            if pageChanged { position = next.initialOffset }
            guard let text = try? String(contentsOf: next.book.section(next.index), encoding: .utf8) else {
                failed()
                return
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = CGFloat(style.spacing)
            paragraph.paragraphSpacing = CGFloat(style.spacing) + 6
            paragraph.lineBreakMode = .byWordWrapping
            textView.backgroundColor = style.paper.background
            textView.indicatorStyle = style.paper == .night ? .white : .black
            textView.attributedText = NSAttributedString(string: text, attributes: [
                .font: style.typeface.font(CGFloat(style.size)),
                .foregroundColor: style.paper.ink, .paragraphStyle: paragraph
            ])
            restore = true
        }
        setNeedsLayout()
    }

    private func failed() {
        message.text = BookError.missing.localizedDescription
        message.isHidden = false
        textView.isHidden = true
        pdfView.isHidden = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let config, bounds.width > 0, bounds.height > 0 else { return }
        let resized = lastSize != bounds.size
        guard resized || restore else { return }
        lastSize = bounds.size
        displaying = true
        overlay.frame = bounds
        message.frame = bounds.insetBy(dx: 30, dy: 20)
        pdfView.frame = bounds
        textView.frame = bounds
        if config.book.isPDF {
            if resized {
                pdfView.autoScales = true
                if let page = pdfView.document?.page(at: config.index) { pdfView.go(to: page) }
            }
        } else {
            let padding = max((bounds.width - 780) / 2, min(bounds.width / 5, CGFloat(config.style.margin)))
            textView.textContainerInset = UIEdgeInsets(top: 28, left: padding, bottom: 40, right: padding)
            textView.layoutManager.ensureLayout(for: textView.textContainer)
            textView.layoutIfNeeded()
            let height = max(0, textView.contentSize.height - bounds.height)
            textView.setContentOffset(CGPoint(x: 0, y: CGFloat(position) * height), animated: false)
        }
        restore = false
        displaying = false
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !displaying, !restore, let config, !config.book.isPDF, scrollView === textView else { return }
        let height = textView.contentSize.height - textView.bounds.height
        guard height > 0 else { return }
        position = min(0.9999, max(0, Double(textView.contentOffset.y / height)))
        config.onScroll(position)
    }

    private func select(_ path: [CGPoint]) {
        guard let config else { return }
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
                text = textView.text ?? ""
                let layout = textView.layoutManager
                let container = textView.textContainer
                let inset = textView.textContainerInset
                let visible = textView.bounds.offsetBy(dx: -inset.left, dy: -inset.top)
                let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
                let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                boxes = InkSelection.words(in: text, range: characters) { [self] span in
                    let range = layout.glyphRange(forCharacterRange: span, actualCharacterRange: nil)
                    let rect = layout.boundingRect(forGlyphRange: range, in: container)
                        .offsetBy(dx: inset.left, dy: inset.top)
                    return overlay.convert(rect, from: textView)
                }
            }
            let found = try InkSelection.select(path: path, words: boxes, text: text)
            let top = (path.first?.y ?? 0) > bounds.midY
            config.onSelection(found, top)
        } catch { config.onError(error.localizedDescription) }
    }
}

private final class InkOverlay: UIView {
    var completed: (([CGPoint]) -> Void)?
    private let ink = CAShapeLayer()
    private var points: [CGPoint] = []
    private var path = UIBezierPath()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
        backgroundColor = .clear
        ink.strokeColor = UIColor.systemTeal.cgColor
        ink.fillColor = UIColor.clear.cgColor
        ink.lineWidth = 3.5
        ink.lineJoin = .round
        ink.lineCap = .round
        layer.addSublayer(ink)
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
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
