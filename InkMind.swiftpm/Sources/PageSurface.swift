import SwiftUI
import PDFKit
import CoreText

enum Typeface: String, CaseIterable {
    case georgia = "Georgia", palatino = "Palatino", times = "Times New Roman", york = "New York"
    case avenir = "Avenir Next", verdana = "Verdana", system = "Системный"
    case ptSerif = "PT Serif", ptSans = "PT Sans", merriweather = "Merriweather", literata = "Literata"
    case lora = "Lora", openSans = "Open Sans", roboto = "Roboto"
    case openDyslexic = "OpenDyslexic"

    private static let registered: [Typeface:String] = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        var result = [Typeface:String]()
        for face:Typeface in [.ptSerif,.ptSans,.merriweather,.literata,.lora,.openSans,.roboto] {
            let resource = face.rawValue.lowercased().replacingOccurrences(of:" ",with:"")
            guard let url = bundle.url(forResource:resource,withExtension:"ttf") ??
                    bundle.url(forResource:resource,withExtension:"ttf",subdirectory:"Resources"),
                  let provider = CGDataProvider(url:url as CFURL), let font = CGFont(provider),
                  let name = font.postScriptName else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL,.process,nil)
            result[face] = name as String
        }
        for variant in ["Regular","Bold","Italic","BoldItalic"] {
            let resource = "OpenDyslexic-" + variant
            guard let url = bundle.url(forResource:resource,withExtension:"otf") ??
                    bundle.url(forResource:resource,withExtension:"otf",subdirectory:"Resources") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL,.process,nil)
            if variant == "Regular" { result[.openDyslexic] = resource }
        }
        return result
    }()

    func font(_ size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size)
        if self == .system { return base }
        if self == .york, let descriptor = base.fontDescriptor.withDesign(.serif) {
            return UIFont(descriptor: descriptor, size: size)
        }
        let names: [Typeface: String] = [.palatino: "Palatino-Roman", .times: "TimesNewRomanPSMT",
                                        .avenir: "AvenirNext-Regular"]
        if let name = Self.registered[self], let font = UIFont(name:name,size:size) {
            if self == .openDyslexic { return font }
            let axis = NSNumber(value:0x77676874) // wght
            let descriptor = font.fontDescriptor.addingAttributes([.init(rawValue:kCTFontVariationAttribute as String):[axis:400]])
            return UIFont(descriptor:descriptor,size:size)
        }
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
    let tracking: Double
    let inlinePictures: Bool
    var monochrome: Bool = InkMode.active
}

struct PageSurface: UIViewRepresentable {
    let book: Book
    let stopLine: ReadingStop
    let index: Int
    let initialOffset: Double
    let jumpID: UUID
    let style: Typography
    let spread: Bool
    let selecting: Bool
    let circle: InkColor
    let tool: MarkTool?
    let pigment: Pigment
    let pendingSticker: Data?
    let choosingSticker: Bool
    let strokeWidth: Double
    var onClip:(UIImage)->Void
    var intercept:(Int)->Bool
    let marks: [Annotation]
    var onTransform:(Annotation)->Void
    let eraseMode: EraseMode
    var onTrim: ([Annotation]) -> Void
    var onMark: (Annotation, Bool) -> Void
    var onGame: (DrawnBoard) -> Void
    var onFigure: (String) -> Void
    var onFootnote: (String) -> Void
    let turns: PageTurns
    let passage: Passage?
    let requestID: UUID
    let reply: String?
    let animated: Bool
    let script: Bool
    var onSelection: (Passage) -> Void
    var onError: (String) -> Void
    var onPlace: (Int, Int, Double, NSRange) -> Void
    var onSize: (CGSize, Int) -> Void
    var onStep: (Int, PageSample) -> Void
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
enum Typesetter {
    // Match the link to the page even when the reader chooses burgundy body text.
    static func referenceColor(_ style:Typography)->UIColor {
        if InkMode.active {return .black}
        let blue = style.printColor == .seal || style.printColor == .brown
        if style.paper == .night {return UIColor(rgb:blue ? 0x7ADDF3:0xFFA087)}
        return UIColor(rgb:blue ? 0x005987:0xA31A45)
    }
    static func typeset(_ text: String, _ style: Typography, flow:[FlowSpan]?=nil) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = style.spacing
        paragraph.paragraphSpacing = style.spacing * 0.6
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineBreakStrategy = []
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: style.typeface.font(style.size), .foregroundColor: style.printColor.printed(on: style.paper), .paragraphStyle: paragraph
        ])
        if style.tracking > 0 {
            result.addAttribute(.kern,value:style.tracking,range:NSRange(location:0,length:result.length))
        }
        let source = text as NSString
        if let flow {
            for span in flow where span.italic != true && span.bold != true && span.fits(source.length) {
                if let note=span.note {
                    let accent: UIColor = InkMode.active ? .white : referenceColor(style)
                    result.addAttributes([.font:style.typeface.font(max(11,style.size*0.72)),
                                          .foregroundColor:accent,.underlineColor:accent,
                                          .baselineOffset:style.size*0.31,
                                          .underlineStyle:NSUnderlineStyle.single.rawValue,
                                          NSAttributedString.Key("InkMindFootnote"):note],range:span.range)
                    if InkMode.active {
                        result.addAttributes([.backgroundColor: UIColor.black,
                            .font: UIFont.monospacedDigitSystemFont(ofSize:max(13,style.size*0.75),weight:.bold),
                            .underlineStyle: 0, .kern: 1.5], range:span.range)
                    }
                } else {
                    let title=NSMutableParagraphStyle()
                    title.alignment=span.centered ? .center : .natural
                    title.paragraphSpacingBefore=span.level==1 ? 18:10
                    title.paragraphSpacing=span.level==1 ? 15:10
                    let base=style.typeface.font(style.size*(span.level==1 ? 1.34:1.13))
                    let font=base.fontDescriptor.withSymbolicTraits(.traitBold).map{UIFont(descriptor:$0,size:base.pointSize)} ?? base
                    result.addAttributes([.font:font,.paragraphStyle:title],range:span.range)
                }
            }
        } else if let first = text.range(of: "\n\n"), text[..<first.lowerBound].count < 65,
           !text[..<first.lowerBound].contains("\n") {
            let title = NSMutableParagraphStyle()
            title.alignment = .center
            title.paragraphSpacing = 10
            let length = NSRange(first, in: text).location
            result.addAttributes([.font: style.typeface.font(style.size * 1.38), .paragraphStyle: title],
                                 range: NSRange(location: 0, length: length + 1))
        }
        // Apply emphasis after heading fonts and links, preserving their sizes and weights.
        for span in flow ?? [] where (span.italic==true || span.bold==true) && span.fits(source.length) {
            result.enumerateAttribute(.font,in:span.range) { value,range,_ in
                guard let base=value as? UIFont else{return}
                let traits=base.fontDescriptor.symbolicTraits.union(span.bold==true ? .traitBold:.traitItalic)
                if let desc=base.fontDescriptor.withSymbolicTraits(traits) {
                    result.addAttribute(.font,value:UIFont(descriptor:desc,size:base.pointSize),range:range)
                } else if span.italic==true {
                    result.addAttribute(.obliqueness,value:0.20,range:range)
                }
            }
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
    private var pictures = [PictureView]()
    private(set) var source = NSAttributedString(string: "")
    private(set) var span = NSRange(location: 0, length: 0)
    private var padding: CGFloat = 0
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

    func clearPictures() {
        pictures.forEach { $0.removeFromSuperview() }
        pictures.removeAll()
        sheet.accessibilityCustomActions = nil
    }

    func picture(at point: CGPoint) -> PictureView? {
        pictures.first { $0.frame.contains(point) }
    }

    func display(_ story: NSAttributedString, span: NSRange, padding: CGFloat, book: Book,
                 open: @escaping (String) -> Void) {
        clearPictures()
        self.span = span
        self.padding = padding
        source = story.attributedSubstring(from: span)
        sheet.show(source, range: NSRange(location: 0, length: 0), phase: .still)
        let width = max(1, bounds.width - 2 * padding)
        let height = sheet.measure(width)
        sheet.frame = CGRect(x: padding, y: 14, width: width, height: height)
        sheet.accessibilityLabel = source.string
        let all = NSRange(location:0,length:source.length)
        source.enumerateAttribute(InlinePictures.key,in:all) { [self] value, range, _ in
            guard let number = value as? Int else { return }
            let file = book.illustration(number)
            guard let size = InlinePictures.size(at:file) else { return }
            let glyph = sheet.layout.glyphIndexForCharacter(at:range.location)
            guard glyph < sheet.layout.numberOfGlyphs else { return }
            let frame = InlinePictures.frame(for:glyph,in:sheet.layout,size:size,width:width)
            let view = PictureView(file:file,frame:frame,number:number,offset:span.location + range.location,
                                   scale:traitCollection.displayScale)
            sheet.addSubview(view)
            pictures.append(view)
        }
        if !pictures.isEmpty {
            sheet.accessibilityCustomActions = pictures.map { picture in
                let title = picture.title
                return UIAccessibilityCustomAction(name:"Увеличить · \(title)") { _ in open(title); return true }
            }
        }
        contentSize = CGSize(width: bounds.width, height: height + 28)
        isScrollEnabled = contentSize.height > bounds.height + 1
        contentOffset = .zero
    }

    func words(_ text: String, in overlay: UIView) -> [WordBox] {
        let layout = sheet.layout
        return InkSelection.words(in: text, range: span) { [self] range in
            let local = NSRange(location: range.location - span.location, length: range.length)
            guard local.location >= 0, local.location < source.length,
                  source.attribute(InlinePictures.key,at:local.location,effectiveRange:nil) == nil else { return nil }
            let glyphs = layout.glyphRange(forCharacterRange: local, actualCharacterRange: nil)
            let box = layout.boundingRect(forGlyphRange: glyphs, in: sheet.column).offsetBy(dx: 0, dy: 4)
            return overlay.convert(box, from: sheet)
        }
    }

    func footnote(at point:CGPoint)->(text:String,offset:Int)? {
        var closest:(text:String,offset:Int)?, distance=CGFloat.infinity
        let key=NSAttributedString.Key("InkMindFootnote")
        source.enumerateAttribute(key,in:NSRange(location:0,length:source.length)) { value,range,_ in
            guard let note=value as? String else{return}
            let rect=self.selectionRect(NSRange(location:self.span.location+range.location,length:range.length))
            guard rect.insetBy(dx:-10,dy:-7).contains(point) else{return}
            let d=hypot(rect.midX-point.x,rect.midY-point.y)
            if d<distance {distance=d;closest=(note,self.span.location+range.location)}
        }
        return closest
    }

    func selectionRect(_ range: NSRange) -> CGRect {
        let local = NSRange(location: range.location - span.location, length: range.length)
        let glyphs = sheet.layout.glyphRange(forCharacterRange: local, actualCharacterRange: nil)
        let rect = sheet.layout.boundingRect(forGlyphRange: glyphs, in: sheet.column)
        return rect.offsetBy(dx: sheet.frame.minX, dy: sheet.frame.minY + 4 - contentOffset.y)
    }
}

final class ReadingSurface: UIView {
    private let leaves = [Leaf(frame: .zero), Leaf(frame: .zero)]
    private let gutter = UIView()
    private let pdfView = PDFView()
    private let clearing = InkClearing(frame: .zero)
    private let overlay = InkOverlay()
    private let marginalia = Marginalia()
    private let handles = StickerTouch()
    private let restLayer = UIView()
    private var firstVisit = true
    private var glowTask: Task<Void,Never>?
    private var pendingTurn: Task<Void,Never>?
    private let pageTap = UITapGestureRecognizer()
    private let message = UILabel()
    private var config: PageSurface?
    private var section = NSAttributedString(string: "")
    private var plainSection = NSAttributedString(string: "")
    private var pictures = Set<Int>()
    private var flow:[Int:[FlowSpan]]?
    private var spans = [NSRange]()
    private var first = 0
    private var columns = 1
    private var position: Double = 0
    private var lastSize: CGSize = .zero
    private var needsPages = true
    private var currentID: UUID?
    private var canShow = true
    private var strokes = [(id: UUID, path: [CGPoint])]()
    private var strokeTime: TimeInterval = 0
    private var questionTask: Task<Void, Never>?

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
        [gutter, pdfView, message, restLayer, marginalia, clearing, overlay, handles].forEach { addSubview($0) }
        overlay.completed = { [weak self] path in self?.select(path) }
        overlay.onCut = { [weak self] area in self?.marginalia.liveCut = area }
        handles.marks=marginalia
        handles.isMultipleTouchEnabled=true
        handles.tapped={ [weak self] item in self?.config?.onMark(item,false) }
        handles.commit={ [weak self] item,point in self?.move(item,to:point) }
        restLayer.isUserInteractionEnabled = false
        restLayer.clipsToBounds = true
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
        if !handles.isHidden && handles.point(inside:gesture.location(in:self),with:nil) { return }
        let touch=gesture.location(in:self)
        if !config.selecting, !config.book.isPDF,
           let leaf=leaves.first(where:{!$0.isHidden && $0.frame.contains(touch)}),
           let note=leaf.footnote(at:CGPoint(x:touch.x-leaf.frame.minX,y:touch.y-leaf.frame.minY)) {
            config.stopLine.mark(note.offset)
            config.onFootnote(note.text);return
        }
        if let mark = marginalia.hit([gesture.location(in: self)]), [.note, .sticker, .favorite].contains(mark.tool) {
            config.onMark(mark, false)
            return
        }
        guard !config.selecting else { return }
        if !config.book.isPDF, let leaf = leaves.first(where:{ !$0.isHidden && $0.frame.contains(touch) }),
           let picture = leaf.picture(at:gesture.location(in:leaf.sheet)) {
            config.stopLine.mark(picture.offset)
            config.onFigure(picture.title)
            return
        }
        if config.book.isPDF && pdfView.scaleFactor > pdfView.scaleFactorForSizeToFit * 1.03 {
            rememberTap(touch)
            config.onCenter()
            return
        }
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
        else { rememberTap(location); config.onCenter() }
    }

    private func rememberTap(_ point: CGPoint) {
        guard let config, ReadingStop.enabled else { return }
        if config.book.isPDF, let page = pdfView.document?.page(at: config.index) {
            let at = page.characterIndex(at: pdfView.convert(point, to:page))
            if at != NSNotFound && at >= 0 { config.stopLine.mark(at) }
        } else if let leaf = leaves.first(where:{ !$0.isHidden && $0.frame.contains(point) }),
                  let word = leaf.words(section.string,in:overlay).first(where:{ $0.rect.insetBy(dx:-3,dy:-2).contains(point) }) {
            config.stopLine.mark(word.range.location)
        }
    }

    private func clearRest() {
        glowTask?.cancel()
        restLayer.layer.removeAllAnimations()
        restLayer.subviews.forEach { $0.removeFromSuperview() }
    }

    func welcomeBack() {
        clearRest()
        guard config?.stopLine.highlight != nil else { return }
        glowTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(210)) } catch { return }
            self?.drawRest()
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self else { return }
            let duration = UIAccessibility.isReduceMotionEnabled ? 0.0 : 0.55
            UIView.animate(withDuration:duration) { self.restLayer.alpha = 0 }
        }
    }

    private func drawRest() {
        guard let config, let offset = config.stopLine.highlight, config.passage == nil else { return }
        var rows = [CGRect]()
        var target: CGRect
        if config.book.isPDF, let page = pdfView.document?.page(at: config.index) {
            let n = page.numberOfCharacters
            guard n > offset, n < 60000,
                  let hit = page.selection(for: NSRange(location:offset,length:1)),
                  let visible = page.selection(for:NSRange(location:0,length:n)) else { return }
            target = pdfView.convert(hit.bounds(for:page), from:page)
            rows = visible.selectionsByLine().map { pdfView.convert($0.bounds(for:page),from:page) }
        } else {
            guard let leaf = leaves.first(where:{ !$0.isHidden && NSLocationInRange(offset, $0.span) }) else { return }
            let hit = leaf.selectionRect(NSRange(location:offset,length:1))
            target = hit.offsetBy(dx:leaf.frame.minX,dy:leaf.frame.minY)
            let layout = leaf.sheet.layout
            layout.enumerateLineFragments(forGlyphRange: NSRange(location:0,length:layout.numberOfGlyphs)) {
                _, used, _, _, _ in
                rows.append(self.convert(used.offsetBy(dx:0,dy:4), from:leaf.sheet))
            }
        }
        rows = rows.filter { $0.width > 1 && $0.height > 0 && $0.intersects(bounds) }
        guard !target.isNull, let closest = rows.indices.min(by:{
            abs(rows[$0].midY - target.midY) < abs(rows[$1].midY - target.midY)
        }) else { return }
        let color: UIColor = InkMode.active ? .black : (config.style.paper == .night ? .systemYellow : UIColor(rgb:0xDA9617))
        restLayer.frame = bounds
        restLayer.alpha = 1
        for i in ReadingEstimate.group(around:closest,total:rows.count) {
            let band = UIView(frame:rows[i].insetBy(dx:-3,dy:0))
            band.backgroundColor = color.withAlphaComponent(i == closest ? (InkMode.active ? 0.19 : 0.28) : 0.11)
            band.layer.cornerRadius = InkMode.active ? 0 : 3
            restLayer.addSubview(band)
        }
        let marker = UIView(frame:CGRect(x:target.minX, y:target.maxY, width:max(9,target.width), height:2))
        marker.backgroundColor = color.withAlphaComponent(0.82)
        restLayer.addSubview(marker)
    }

    @objc private func swiped(_ sender: UISwipeGestureRecognizer) {
        turn(sender.direction == .left ? 1 : -1)
    }

    private func sample(_ config: PageSurface, _ direction: Int) -> PageSample {
        guard direction > 0 else { return PageSample(units:0,pages:0,words:0) }
        if config.book.isPDF {
            let document = pdfView.document
            let text = document?.allowsCopying == true ? document?.page(at:config.index)?.string ?? "" : ""
            return PageSample(units:1,pages:1,words:PageSample.wordCount(text))
        }
        guard spans.indices.contains(first) else { return PageSample(units:0,pages:0,words:0) }
        let last = min(first + columns - 1, spans.count - 1)
        let range = NSUnionRange(spans[first],spans[last])
        let text = (section.string as NSString).substring(with:range)
        return PageSample(units:range.length,pages:last-first+1,words:PageSample.wordCount(text))
    }

    private func move(_ source:Annotation,to point:CGPoint) {
        guard let config, config.index == source.section else {return}
        var mark=source
        if config.book.isPDF,let page=pdfView.document?.page(at:config.index) {
            mark.points=[pdfView.convert(point,to:page)]
        } else {
            let words=leaves.filter{!$0.isHidden}.flatMap{$0.words(section.string,in:overlay)}
            func distance(_ box:WordBox)->CGFloat {hypot(box.rect.midX-point.x,box.rect.midY-point.y)}
            guard let anchor=words.min(by:{distance($0)<distance($1)}),anchor.rect.height>0 else{return}
            mark.range=anchor.range
            mark.quote=(section.string as NSString).substring(with:anchor.range)
            mark.points=[CGPoint(x:(point.x-anchor.rect.minX)/anchor.rect.height,y:(point.y-anchor.rect.minY)/anchor.rect.height)]
        }
        config.onTransform(mark)
    }

    func turn(_ direction: Int,skipInsert:Bool=false,refreshed:Bool=false) {
        guard let config, config.passage == nil else { return }
        if InkMode.active && !refreshed {
            guard pendingTurn == nil else{return}
            pendingTurn=Task { @MainActor [weak self] in
                try? await Task.sleep(for:.milliseconds(145))
                guard !Task.isCancelled,let self else{return}
                self.pendingTurn=nil
                self.turn(direction,skipInsert:skipInsert,refreshed:true)
            }
            return
        }
        handles.reset()
        if !skipInsert && config.intercept(direction) {return}
        clearRest()
        let target = first + columns * direction
        guard !config.book.isPDF, spans.indices.contains(target) else {
            guard (0..<config.book.count).contains(config.index + direction) else { return }
            config.onStep(direction, sample(config,direction))
            config.onTurn(direction)
            return
        }
        config.onStep(direction, sample(config,direction))
        if !clearing.isHidden { clearInk() }
        first = target
        position = Double(spans[first].location) / Double(max(1, section.length))
        showLeaves()
    }

    func configure(_ next: PageSurface) {
        let changed = config?.index != next.index || config?.book.id != next.book.id || config?.jumpID != next.jumpID
        if changed { pendingTurn?.cancel();pendingTurn=nil;handles.reset();clearRest() }
        if next.passage != nil && config?.passage == nil { clearRest() }
        handles.isHidden = next.selecting || next.passage != nil || (next.tool != nil && !next.choosingSticker) || next.pendingSticker != nil
        if changed || !next.selecting || next.passage != nil { questionTask?.cancel(); questionTask = nil }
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
                if config?.book.id != next.book.id {
                    flow=nil
                    pictures.removeAll()
                    if let data=try? Data(contentsOf:next.book.media),
                       let media=try? JSONDecoder().decode(BookMedia.self,from:data) {
                        flow=media.flow
                        pictures=Set(media.pictures)
                    }
                }
                plainSection = Typesetter.typeset(text, next.style,flow:flow?[next.index])
                canShow = plainSection.length > 0
            } else { canShow = false }
        }
        if config?.tool != next.tool || changed { strokes.removeAll() }
        else if config?.marks != next.marks {
            let ids = Set(next.marks.map(\.id))
            strokes.removeAll { !ids.contains($0.id) }
        }
        if config?.animated != next.animated || config?.script != next.script { clearInk() }
        let redraw = config?.marks != next.marks || config?.passage?.id != next.passage?.id
        config = next
        next.turns.page = self
        overlay.isHidden = (!next.selecting && next.tool == nil) || next.passage != nil || !canShow
        pageTap.isEnabled = overlay.isHidden
        overlay.marking = next.tool != nil
        let color = next.tool == nil ? next.circle.dye : next.pigment.color(!next.book.isPDF && next.style.paper == .night)
        overlay.partial = next.tool == .erase && next.eraseMode == .partial
        overlay.setInk(color, tool:next.tool, thickness:next.strokeWidth)
        marginalia.choosing=next.choosingSticker
        marginalia.isHidden = next.passage != nil && !InkMode.active
        if needsPages { setNeedsLayout() }
        else {
            // Restore the book's ranges before projecting its annotations again.
            showInk()
            if redraw { repaint() }
        }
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
        handles.frame = bounds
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
            if let page = pdfView.document?.page(at: config.index) {
                pdfView.go(to: page)
                let text = pdfView.document?.allowsCopying == true && page.numberOfCharacters < 60000 ? (page.string ?? "") : ""
                config.stopLine.display(section:config.index,text:text,
                    span:NSRange(location:0,length:min(text.utf16.count,page.numberOfCharacters)),fraction:0)
            }
            repaint()
            reportSize(bounds.size, columns: 1)
        } else {
            let viewport=window?.bounds.size ?? bounds.size
            columns = config.spread && viewport.width>viewport.height && bounds.width>=800 && bounds.width>bounds.height ? 2:1
            let width = floor(bounds.width / CGFloat(columns))
            let padding = margins(width, config.style)
            let size = CGSize(width: width - 2 * padding, height: max(1, bounds.height - 38))
            section = config.style.inlinePictures ?
                InlinePictures.layout(plainSection,book:config.book,pictures:pictures,page:size) : plainSection
            spans = Typesetter.pages(section, size: size)
            reportSize(size, columns: columns)
            let anchor = Int((position * Double(section.length)).rounded())
            let page = spans.lastIndex(where: { $0.location <= anchor }) ?? 0
            first = page - page % columns
            gutter.frame = CGRect(x: width, y: 16, width: 0.5, height: bounds.height - 32)
            gutter.backgroundColor = config.style.paper.ink.withAlphaComponent(0.18)
            gutter.isHidden = columns == 1
            showLeaves()
        }
        showInk()
        if firstVisit { firstVisit = false; welcomeBack() }
        else if restLayer.alpha > 0 && !restLayer.subviews.isEmpty {
            restLayer.subviews.forEach { $0.removeFromSuperview() }
            drawRest()
        }
    }

    private func reportSize(_ size: CGSize, columns: Int) {
        let id = config?.jumpID
        DispatchQueue.main.async { [weak self] in
            guard let config = self?.config, config.jumpID == id else { return }
            config.onSize(size, columns)
        }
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
            guard !leaf.isHidden else { leaf.clearPictures(); continue }
            leaf.frame = CGRect(x: CGFloat(i) * width, y: 0, width: width, height: bounds.height)
            leaf.display(section, span: spans[first + i], padding: margins(width, config.style),book:config.book) {
                [weak self] title in self?.config?.onFigure(title)
            }
        }
        repaint()
        let page = first / columns + 1
        let count = (spans.count + columns - 1) / columns
        let saved = position
        guard spans.indices.contains(first) else { return }
        let visible = NSUnionRange(spans[first], spans[min(first + columns - 1, spans.count - 1)])
        config.stopLine.display(section:config.index,text:section.string,span:visible,fraction:saved)
        DispatchQueue.main.async { [weak self] in
            guard self?.config?.jumpID == config.jumpID else { return }
            config.onPlace(page, count, saved, visible)
        }
    }

    private func clearInk() {
        clearing.reset()
        currentID = nil
    }

    private func showInk() {
        guard let config, canShow else { return }
        if InkMode.active {
            if currentID != nil { clearInk() }
            return
        }
        guard let passage = config.passage else {
            if currentID != nil {
                currentID = nil
                clearing.restorePage()
            }
            return
        }
        let id = config.requestID
        if currentID != id {
            clearInk()
            currentID = id
            if config.book.isPDF, let page = pdfView.document?.page(at: config.index),
               let hit = page.selection(for: passage.range) {
                let box = pdfView.convert(hit.bounds(for: page), from: page).intersection(bounds)
                clearing.begin(frame: bounds, focus: box.isEmpty ? bounds : box, config: config)
            } else if let leaf = leaves.first(where: { !$0.isHidden && NSIntersectionRange($0.span, passage.range) == passage.range }) {
                clearing.begin(frame: leaf.frame, focus: leaf.selectionRect(passage.range), config: config)
            } else {
                DispatchQueue.main.async { [weak self] in
                    if self?.currentID == id { config.onRestore() }
                }
                return
            }
        }
        clearing.receive(config.reply, config: config)
    }

    @objc private func repaint() {
        guard let config, config.passage == nil || InkMode.active else { return }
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
        questionTask?.cancel()
        let gesture = (config.selecting || config.tool == .pencil || config.tool == .pen) ? PageGesture.recognize(path) : nil
        if config.tool == .capture {
            guard !config.book.isPDF || pdfView.document?.allowsCopying==true else {config.onError("В этом PDF копирование запрещено");return}
            let region=path.reduce(CGRect.null){$0.union(CGRect(origin:$1,size:.zero))}.intersection(bounds).integral
            guard region.width>14 && region.height>14 else {config.onError("Обведите фрагмент или проведите по диагонали");return}
            let format=UIGraphicsImageRendererFormat();format.scale=min(2,1800/max(region.width,region.height))
            overlay.isHidden=true
            let capture=UIGraphicsImageRenderer(size:region.size,format:format).image { context in
                context.cgContext.translateBy(x:-region.minX,y:-region.minY)
                if let end=path.last,path.count>6,hypot(end.x-start.x,end.y-start.y)<max(region.width,region.height)*0.28 {
                    let p=UIBezierPath();p.move(to:start);path.dropFirst().forEach{p.addLine(to:$0)};p.close();p.addClip()
                }
                config.style.paper.background.setFill();context.fill(region)
                drawHierarchy(in:bounds,afterScreenUpdates:true)
            }
            overlay.isHidden=false
            config.onClip(capture);return
        }
        if let tool = config.tool {
            if tool == .sticker && config.pendingSticker == nil {
                if let hit = marginalia.hit(path), hit.tool == .sticker { config.onMark(hit, false) }
                else { config.onError("Нажмите инструмент стикера для нового рисунка.") }
                return
            }
            if tool == .erase {
                if config.eraseMode == .partial {
                    config.onTrim(marginalia.trimmed(by: path))
                } else if let hit = marginalia.hit(path) { config.onMark(hit, true) }
                return
            }
            if tool == .note, let hit = marginalia.hit(path), hit.tool == .note {
                config.onMark(hit, false)
                return
            }
            if (tool.freehand || tool == .sticker || tool == .highlight) && gesture != .heart && config.book.isPDF, let page = pdfView.document?.page(at: config.index), path.count > 1 || tool == .sticker || tool.freehand {
                var mark = Annotation(section: config.index, range: NSRange(location: 0, length: 0),
                                      quote: "Рисунок", tool: tool, pigment: config.pigment,
                                      points: path.map { pdfView.convert($0, to: page) })
                if tool == .sticker { mark.points = [pdfView.convert(start, to: page)]; mark.sticker = config.pendingSticker }
                record(mark, path: path, config: config)
                return
            }
        }
        do {
            let text: String
            let boxes: [WordBox]
            let visible: NSRange
            if config.book.isPDF {
                guard let document = pdfView.document, document.allowsCopying,
                      let page = document.page(at: config.index),
                      let string = page.string, !string.isEmpty else { throw BookError.noText }
                text = string
                let length = min(page.numberOfCharacters, (string as NSString).length)
                guard length < 60000 else { throw BookError.tooLarge }
                visible = NSRange(location: 0, length: length)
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
                visible = leaf.span
                boxes = leaf.words(text, in: overlay)
            }
            func nearest(_ p: CGPoint) -> WordBox? {
                func distance(_ box: WordBox) -> CGFloat {
                    let r = box.rect
                    return hypot(max(0, r.minX - p.x, p.x - r.maxX), abs(r.midY - p.y))
                }
                return boxes.min { distance($0) < distance($1) }
            }
            if gesture == .heart || (gesture == .question && config.selecting) {
                let box = path.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                guard let anchor = nearest(CGPoint(x: box.midX, y: box.midY)) else { throw SelectionError.missed }
                let paragraph = try PageGesture.paragraph(text, at: anchor.range.location, within: visible)
                if gesture == .heart {
                    if let existing = config.marks.first(where: { $0.tool == .favorite && $0.range == paragraph.range }) {
                        config.onMark(existing, false)
                    } else {
                        config.onMark(Annotation(section: config.index, range: paragraph.range,
                                                quote: String(paragraph.text.prefix(1596)), tool: .favorite,
                                                pigment: config.pigment, date: Date()), false)
                    }
                } else {
                    // Let the reader finish the dot before a tap can dismiss the answer.
                    questionTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(520))
                        guard !Task.isCancelled, self?.config?.jumpID == config.jumpID,
                              self?.config?.selecting == true else { return }
                        config.onSelection(paragraph)
                    }
                }
                return
            }
            guard let tool = config.tool else {
                config.onSelection(try InkSelection.select(path: path, words: boxes, text: text))
                return
            }
            guard let word = nearest(start), let last = nearest(path.last ?? start) else { throw SelectionError.missed }
            let range: NSRange
            if tool.freehand || tool == .sticker { range = word.range }
            else if tool == .highlight { range = NSUnionRange(word.range, last.range) }
            else if let hit = try? InkSelection.select(path: path, words: boxes, text: text) {
                range = hit.range
            } else { range = NSUnionRange(word.range, last.range) }
            var mark = Annotation(section: config.index, range: range,
                                  quote: String((text as NSString).substring(with: range).prefix(1596)),
                                  tool: tool, pigment: config.pigment)
            if tool.freehand || tool == .sticker || (tool == .highlight && path.count > 1) {
                if tool == .sticker { mark.sticker = config.pendingSticker }
                let points = tool == .sticker ? [start] : path
                let base = boxes.first(where: { $0.range.location == range.location }) ?? word
                mark.points = points.map { CGPoint(x: ($0.x - base.rect.minX) / base.rect.height,
                                                 y: ($0.y - base.rect.minY) / base.rect.height) }
            }
            record(mark, path: path, config: config)
        } catch { config.onError(error.localizedDescription) }
    }
}

private final class InkOverlay: UIView {
    private var marker: UIColor?
    private var thickness: CGFloat = 30
    func setInk(_ color: UIColor, tool: MarkTool?, thickness: CGFloat) {
        marker = tool == .highlight ? color : nil
        self.thickness = thickness
        ink.strokeColor = color.withAlphaComponent(0.76).cgColor
        ink.lineWidth = tool?.freehand == true ? thickness : 2.4
        canSnap = tool?.freehand == true
    }
    override func draw(_ rect: CGRect) {
        if let marker { MarkerPaint.paint(MarkerPaint.bands(points, thickness: thickness), color: marker) }
    }
    var onCut: ((CGPath?) -> Void)?
    var partial = false { didSet { if oldValue && !partial { onCut?(nil) } } }
    private func preview() {
        if partial { onCut?(InkCut.outline(points)); return }
        if marker != nil { setNeedsDisplay() } else { ink.path = path.cgPath }
    }
    var marking = false { didSet { tap?.numberOfTapsRequired = marking ? 1 : 2 } }
    private var tap: UITapGestureRecognizer?
    var completed: (([CGPoint]) -> Void)?
    private let ink = CAShapeLayer()
    private var points: [CGPoint] = []
    private var path = UIBezierPath()
    private var canSnap=false
    private var moved=Date()
    private var last=CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
        isOpaque = false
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
            moved=Date();last=point
            let delta = pan.translation(in: self)
            let start = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
            points = [start, point]
            path = UIBezierPath()
            path.move(to: start)
            path.addLine(to: point)
            preview()
        case .changed:
            if hypot(point.x-last.x,point.y-last.y)>4 {moved=Date();last=point}
            if points.count < 1500 {
                points.append(point)
                path.addLine(to: point)
                preview()
            }
        case .ended:
            if partial { onCut?(nil) }
            ink.path = nil
            points.append(point)
            if canSnap && Date().timeIntervalSince(moved)>0.38 && UserDefaults.standard.object(forKey:"snapShapes") as? Bool != false {
                completed?(SnapShape.refine(points) ?? points)
            } else {completed?(points)}
            points = []
            setNeedsDisplay()
        default:
            if partial { onCut?(nil) }
            ink.path = nil
            points = []
            setNeedsDisplay()
        }
    }
}
