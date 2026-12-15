import UIKit
import PDFKit

/// PDFKit cannot reflow a printed page. Split the visible sheet at the first
/// selected line, opening space for the handwriting without altering the PDF.
final class PDFInsertion: UIScrollView {
    private let top = UIView()
    private let bottom = UIView()
    private let paper = UIView()
    private let sheet = InkSheet(frame: .zero)
    private var selection = [CGRect]()
    private var pageBox = CGRect.zero
    private var last: String?
    private var token = UUID()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        overrideUserInterfaceStyle = .light
        isHidden = true
        top.clipsToBounds = true
        bottom.clipsToBounds = true
        sheet.isAccessibilityElement = true
        sheet.accessibilityTraits = .staticText
        [top, bottom, paper, sheet].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func reset() {
        token = UUID()
        isHidden = true
        sheet.stop()
        sheet.isHidden = true
        last = nil
        selection = []
        for view in [top, bottom, paper] {
            view.layer.removeAllAnimations()
            view.subviews.forEach { $0.removeFromSuperview() }
        }
        contentSize = .zero
        contentOffset = .zero
    }

    func prepare(_ pdf: PDFView, index: Int, span: NSRange, animated: Bool, finish: @escaping () -> Void) {
        guard let page = pdf.document?.page(at: index), let hit = page.selection(for: span) else { return }
        frame = pdf.frame
        pageBox = pdf.convert(page.bounds(for: .cropBox), from: page).intersection(pdf.bounds)
        selection = hit.selectionsByLine().map {
            pdf.convert($0.bounds(for: page), from: page).intersection(pdf.bounds)
        }.filter { !$0.isEmpty }
        if selection.isEmpty { selection = [pdf.convert(hit.bounds(for: page), from: page).intersection(pdf.bounds)] }
        guard let first = selection.first, !first.isEmpty else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(2, traitCollection.displayScale)
        let picture = UIGraphicsImageRenderer(bounds: pdf.bounds, format: format).image { _ in
            pdf.drawHierarchy(in: pdf.bounds, afterScreenUpdates: false)
        }
        let copy = UIImageView(image: picture)
        copy.frame = pdf.bounds
        top.frame = pdf.bounds
        top.addSubview(copy)
        paper.frame = pdf.bounds
        for rect in selection {
            let blank = UIView(frame: rect)
            blank.backgroundColor = .white
            paper.addSubview(blank)
        }
        bottom.isHidden = true
        isHidden = false
        paper.alpha = animated ? 0 : 1
        let key = token
        if animated {
            UIView.animate(withDuration: 0.88, animations: { self.paper.alpha = 1 }) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [weak self] in
                    if self?.token == key { finish() }
                }
            }
        }
    }

    func write(_ value: String, config: PageSurface) {
        guard value != last, let first = selection.first, let photo = top.subviews.first as? UIImageView else { return }
        let left = max(pageBox.minX, min(first.minX, pageBox.minX + 24))
        let width = max(60, pageBox.maxX - left - 12)
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = min(width - 50, max(0, first.minX - left))
        style.lineSpacing = 4
        var attributes = InkSheet.handwriting(size: min(32, max(22, first.height * 1.15)))
        if !config.script { attributes[.font] = UIFont.systemFont(ofSize: 21) }
        attributes[.paragraphStyle] = style
        attributes[.foregroundColor] = config.script ? InkSheet.ink : Paper.paper.ink
        let text = NSAttributedString(string: value, attributes: attributes)
        sheet.show(text, range: NSRange(location: 0, length: text.length),
                   phase: config.animated ? .reveal : .still, extending: last.map { value.hasPrefix($0) } ?? false)
        sheet.frame = CGRect(x: left, y: max(0, first.minY - 5), width: width, height: sheet.measure(width))
        sheet.isHidden = false
        sheet.accessibilityLabel = value
        if last == nil {
            top.frame.size.height = first.maxY
            let cover = UIView(frame: CGRect(x: first.minX, y: first.minY, width: bounds.width - first.minX,
                                             height: first.height))
            cover.backgroundColor = .white
            top.addSubview(cover)
            let rest = UIImageView(image: photo.image)
            rest.frame = CGRect(x: 0, y: -first.minY, width: bounds.width, height: bounds.height)
            bottom.addSubview(rest)
            let leading = UIView(frame: CGRect(x: 0, y: 0, width: first.maxX, height: first.height))
            leading.backgroundColor = .white
            bottom.addSubview(leading)
            for view in paper.subviews {
                view.frame.origin.y -= first.minY
                bottom.addSubview(view)
            }
        }
        bottom.isHidden = false
        bottom.frame = CGRect(x: 0, y: sheet.frame.maxY, width: bounds.width, height: bounds.height - first.minY)
        contentSize = CGSize(width: bounds.width, height: bottom.frame.maxY)
        if last == nil && first.minY > bounds.height * 0.65 {
            contentOffset.y = min(contentSize.height - bounds.height, first.minY - bounds.height * 0.55)
        }
        last = value
    }
}
