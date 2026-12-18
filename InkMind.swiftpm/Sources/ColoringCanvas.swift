import SwiftUI
import UIKit

enum ColoringTool: String { case fill, pencil, brush, eraser, eyedropper }
enum ColoringCommand { case undo, redo, clear, fit }

struct ColoringCanvas: UIViewRepresentable {
    let raster: ColoringRaster
    let tool: ColoringTool
    let color: UInt32
    let radius: Double
    let opacity: Double
    let clipped: Bool
    let pencilOnly: Bool
    let command: ColoringCommand
    let commandID: Int
    let numbers: [UInt32]
    let hint: (Int) -> Void
    let changed: () -> Void
    let sampled: (UInt32) -> Void
    let zoomed: (Double) -> Void

    func makeUIView(context: Context) -> ColoringViewport { ColoringViewport(self) }

    func updateUIView(_ view: ColoringViewport, context: Context) {
        view.apply(self)
    }

    static func dismantleUIView(_ view: ColoringViewport, coordinator: ()) {
        view.cancelInput()
        view.delegate = nil
    }
}

// Keep the paper in native pixel coordinates. UIKit applies the same transform
// to all its tiles, so a touch converted to paper coordinates is a raster point.
final class ColoringViewport: UIScrollView, UIScrollViewDelegate {
    private let sheet = UIView()
    private let labels = ColoringNumbers()
    private let cursor = UIView()
    private var settings: ColoringCanvas
    private var raster: ColoringRaster { settings.raster }
    private var referenceSize = CGSize.zero
    private var fit: CGFloat = 1
    private var reportedZoom = 0
    private var adjusting = false
    private var redrawAll = true
    private var tiles = [Int:CALayer]()
    private var currentTouch: UITouch?
    private var drawing = false
    private var startPoint = CGPoint.zero
    private var lastPoint = CGPoint.zero
    private var validTap = false
    private var pressure = 1.0

    init(_ initial: ColoringCanvas) {
        settings = initial
        super.init(frame:.zero)
        contentInsetAdjustmentBehavior = .never
        backgroundColor = UIColor(white:0.45,alpha:0.09)
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        bouncesZoom = false
        delaysContentTouches = false
        isMultipleTouchEnabled = true
        let fingers = [NSNumber(value:UITouch.TouchType.direct.rawValue)]
        panGestureRecognizer.minimumNumberOfTouches = 2
        panGestureRecognizer.allowedTouchTypes = fingers
        pinchGestureRecognizer?.allowedTouchTypes = fingers
        sheet.backgroundColor = .white
        sheet.isMultipleTouchEnabled = true
        sheet.layer.shadowOpacity = 0.13
        sheet.layer.shadowColor = UIColor.black.cgColor
        sheet.layer.shadowOffset = CGSize(width:0,height:3)
        sheet.layer.shadowRadius = 7
        addSubview(sheet)
        labels.isUserInteractionEnabled = false
        labels.isOpaque = false
        labels.backgroundColor = .clear
        addSubview(labels)
        cursor.isUserInteractionEnabled = false
        cursor.layer.borderColor = UIColor.white.cgColor
        cursor.layer.borderWidth = 1.25
        cursor.layer.shadowColor = UIColor.black.cgColor
        cursor.layer.shadowOpacity = 0.8
        cursor.layer.shadowRadius = 1.5
        cursor.layer.shadowOffset = .zero
        cursor.isHidden = true
        addSubview(cursor)
        let tracker = ColoringTouches(target:nil,action:nil)
        tracker.allowedTouchTypes = fingers + [NSNumber(value:UITouch.TouchType.pencil.rawValue)]
        tracker.cancelsTouchesInView = false
        tracker.delaysTouchesBegan = false
        tracker.delaysTouchesEnded = false
        addGestureRecognizer(tracker)
        delegate = self
        loadSheet()
    }

    required init?(coder:NSCoder) { return nil }

    private func loadSheet() {
        adjusting = true
        minimumZoomScale = min(minimumZoomScale,1)
        maximumZoomScale = max(maximumZoomScale,1)
        setZoomScale(1,animated:false)
        for layer in tiles.values { layer.removeFromSuperlayer() }
        tiles.removeAll()
        sheet.frame = CGRect(x:0,y:0,width:raster.width,height:raster.height)
        sheet.layer.shadowPath = UIBezierPath(rect:sheet.bounds).cgPath
        contentSize = sheet.bounds.size
        referenceSize = .zero
        reportedZoom = 0
        redrawAll = true
        adjusting = false
        labels.setNeedsDisplay()
        setNeedsLayout()
    }

    func apply(_ value:ColoringCanvas) {
        let replacing = raster !== value.raster
        let newCommand = value.commandID != settings.commandID
        if replacing || newCommand || settings.tool != value.tool ||
            settings.pencilOnly != value.pencilOnly || settings.numbers != value.numbers {
            cancelInput()
        }
        settings = value
        if replacing { loadSheet() }
        if newCommand && !replacing {
            switch value.command {
            case .undo: if raster.undo() { edited() }
            case .redo: if raster.redo() { edited() }
            case .clear: if raster.clear() { edited() }
            case .fit: referenceSize = .zero
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !adjusting, bounds.width > 1, bounds.height > 1,
              sheet.bounds.width > 0, sheet.bounds.height > 0 else { return }
        adjusting = true
        defer { adjusting = false }
        let resized = referenceSize != bounds.size
        if resized {
            cancelInput()
            referenceSize = bounds.size
            fit = min(max(1,bounds.width-24)/sheet.bounds.width,
                      max(1,bounds.height-24)/sheet.bounds.height)
            maximumZoomScale = max(maximumZoomScale,fit*12)
            minimumZoomScale = fit
            maximumZoomScale = fit*12
            setZoomScale(fit,animated:false)
        }
        let horizontal = max(0,(bounds.width-sheet.frame.width)/2)
        let vertical = max(0,(bounds.height-sheet.frame.height)/2)
        let margin = UIEdgeInsets(top:vertical,left:horizontal,bottom:vertical,right:horizontal)
        if contentInset != margin { contentInset = margin }
        if resized { contentOffset = CGPoint(x:-horizontal,y:-vertical) }
        let percent = Int((zoomScale/fit*100).rounded())
        if reportedZoom != percent {
            reportedZoom = percent
            DispatchQueue.main.async { [weak self] in
                guard let self, self.reportedZoom == percent else { return }
                self.settings.zoomed(Double(percent)/100)
            }
        }
        let dirty = raster.takeDirtyRect()
        if redrawAll || dirty != nil {
            refreshTiles(redrawAll ? sheet.bounds : (dirty ?? .zero))
            redrawAll = false
            labels.setNeedsDisplay()
        }
        labels.frame = bounds
        labels.update(raster:raster,palette:settings.numbers,selection:settings.color,
                      visible:convert(bounds,to:sheet),scale:zoomScale)
    }

    func viewForZooming(in scrollView:UIScrollView) -> UIView? { sheet }
    func scrollViewWillBeginDragging(_ scrollView:UIScrollView) { cancelInput() }
    func scrollViewWillBeginZooming(_ scrollView:UIScrollView, with view:UIView?) { cancelInput() }
    func scrollViewDidZoom(_ scrollView:UIScrollView) { if !adjusting { setNeedsLayout() } }

    // Replace only the small patches touched this frame. A one-pixel overlap
    // avoids hairline gaps at fractional zoom. No idle display link is needed.
    private func refreshTiles(_ dirty:CGRect) {
        let area = dirty.insetBy(dx:-1,dy:-1).intersection(sheet.bounds)
        guard !area.isNull, !area.isEmpty else { return }
        let side = 160
        let columns = (raster.width+side-1)/side
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for row in Int(area.minY)/side ... (Int(ceil(area.maxY))-1)/side {
            for col in Int(area.minX)/side ... (Int(ceil(area.maxX))-1)/side {
                let id = row*columns+col
                let rect = CGRect(x:col*side,y:row*side,width:side+1,height:side+1).intersection(sheet.bounds)
                let w = Int(rect.width), h = Int(rect.height)
                let pixels = raster.rendered(in:rect)
                guard let image = try? ColoringFiles.image(pixels,width:w,height:h) else { continue }
                let patch = tiles[id] ?? CALayer()
                if tiles[id] == nil {
                    patch.frame = rect
                    patch.isOpaque = true
                    patch.minificationFilter = .trilinear
                    tiles[id] = patch
                    sheet.layer.addSublayer(patch)
                }
                patch.contents = image
            }
        }
    }

    private func edited() {
        setNeedsLayout()
        let changed = settings.changed
        DispatchQueue.main.async { changed() }
    }

    private func force(_ touch:UITouch) -> Double {
        guard touch.type == .pencil, touch.maximumPossibleForce > 0, touch.force > 0 else { return pressure }
        return min(1,0.2+sqrt(Double(touch.force/touch.maximumPossibleForce)))
    }

    private func locateCursor(_ point:CGPoint) {
        let diameter = max(4,CGFloat(settings.radius)*2*zoomScale)
        cursor.bounds = CGRect(x:0,y:0,width:diameter,height:diameter)
        cursor.center = sheet.convert(point,to:self)
        cursor.layer.cornerRadius = diameter/2
        cursor.isHidden = false
    }

    fileprivate func start(_ touches:Set<UITouch>, multiple:Bool) {
        if currentTouch?.type == .pencil, !touches.contains(where:{ $0.type == .pencil }) { return }
        if touches.contains(where:{ $0.type == .pencil }) { cancelInput() }
        let pencil = touches.first(where:{ $0.type == .pencil })
        guard currentTouch == nil, !isZooming, !isDragging, !isDecelerating,
              let touch = pencil ?? (!multiple && !settings.pencilOnly ? touches.first : nil) else {
            cancelInput()
            return
        }
        let point = touch.preciseLocation(in:sheet)
        guard sheet.bounds.contains(point) else { return }
        currentTouch = touch
        startPoint = point
        lastPoint = point
        validTap = true
        let tool = settings.tool
        guard settings.numbers.isEmpty, tool != .fill, tool != .eyedropper else { return }
        pressure = 1
        pressure = force(touch)
        drawing = raster.beginStroke(x:Double(point.x),y:Double(point.y),
            color:tool == .eraser ? 0xFFFFFFFF : settings.color,radius:settings.radius,
            opacity:tool == .eraser ? 1 : settings.opacity,pressure:pressure,clipped:settings.clipped,
            softness:tool == .brush ? 0.72 : (tool == .eraser ? 0.08 : 0.22))
        guard drawing else { currentTouch = nil; return }
        locateCursor(point)
        setNeedsLayout()
    }

    fileprivate func move(_ touches:Set<UITouch>,event:UIEvent) {
        guard let touch = currentTouch, touches.contains(touch) else { return }
        if !drawing {
            let point = touch.preciseLocation(in:sheet)
            if hypot(point.x-startPoint.x,point.y-startPoint.y)*zoomScale > 13 { validTap = false }
            return
        }
        for sample in event.coalescedTouches(for:touch) ?? [touch] {
            let point = sample.preciseLocation(in:sheet)
            guard point.x.isFinite, point.y.isFinite, point != lastPoint else { continue }
            pressure = force(sample)
            raster.continueStroke(x:Double(point.x),y:Double(point.y),pressure:pressure)
            lastPoint = point
        }
        locateCursor(lastPoint)
        setNeedsLayout()
    }

    fileprivate func stop(_ touches:Set<UITouch>,event:UIEvent) {
        guard let touch = currentTouch, touches.contains(touch) else { return }
        move(touches,event:event)
        currentTouch = nil
        cursor.isHidden = true
        if drawing {
            drawing = false
            if raster.endStroke() { edited() }
        } else if validTap {
            tap(x:Int(startPoint.x),y:Int(startPoint.y))
        }
    }

    private func tap(x:Int,y:Int) {
        guard x >= 0, y >= 0, x < raster.width, y < raster.height else { return }
        if settings.tool == .eyedropper {
            let sampled = settings.sampled, color = raster.paint[y*raster.width+x]
            DispatchQueue.main.async { sampled(color) }
            return
        }
        if !settings.numbers.isEmpty, settings.tool != .eraser {
            let hint = settings.hint
            guard let region = raster.numberRegion(x:x,y:y) else {
                // Narrow details have no space for a number. The raster can
                // fill them freely and refuses taps on non-paintable lines.
                if raster.fill(x:x,y:y,color:settings.color) { edited() }
                else { DispatchQueue.main.async { hint(0) } }
                return
            }
            if region.radius >= 4, region.area >= 60 {
                let number = region.number(paletteCount:settings.numbers.count)
                guard settings.numbers.firstIndex(of:settings.color) == number-1 else {
                    DispatchQueue.main.async { hint(number) }
                    return
                }
            }
        }
        let color:UInt32 = settings.tool == .eraser ? 0xFFFFFFFF : settings.color
        if raster.fill(x:x,y:y,color:color) { edited() }
    }

    fileprivate func cancelInput() {
        currentTouch = nil
        cursor.isHidden = true
        if drawing {
            drawing = false
            raster.cancelStroke()
            setNeedsLayout()
        }
    }
}

// Observe the complete viewport, including the paper margins. A second finger
// cancels the tentative stroke before the system scroll/zoom gestures begin.
private final class ColoringTouches: UIGestureRecognizer {
    private var canvas:ColoringViewport? { view as? ColoringViewport }
    private var contacts = Set<UITouch>()
    override func canPrevent(_ other:UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other:UIGestureRecognizer) -> Bool { false }
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent) {
        contacts.formUnion(touches)
        canvas?.start(touches,multiple:contacts.count > 1)
    }
    override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent) { canvas?.move(touches,event:event) }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent) {
        canvas?.stop(touches,event:event)
        contacts.subtract(touches)
        if contacts.isEmpty { state = .failed }
    }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent) {
        canvas?.cancelInput()
        state = .failed
    }
    override func reset() {
        contacts.removeAll()
        canvas?.cancelInput()
        super.reset()
    }
}

// The numbers are drawn at display resolution, separate from the saved paint.
// Reveal crowded labels progressively rather than obscuring the line drawing.
private final class ColoringNumbers: UIView {
    private weak var raster:ColoringRaster?
    private var palette = [UInt32]()
    private var selection:UInt32 = 0
    private var visible = CGRect.zero
    private var scale:CGFloat = 1
    private var labels = [Int:NSAttributedString]()

    func update(raster:ColoringRaster,palette:[UInt32],selection:UInt32,visible:CGRect,scale:CGFloat) {
        isHidden = palette.isEmpty
        guard !palette.isEmpty else { return }
        guard self.raster !== raster || self.palette != palette || self.selection != selection ||
              self.visible != visible || self.scale != scale else { return }
        self.raster = raster
        self.palette = palette
        self.selection = selection
        self.visible = visible
        self.scale = scale
        setNeedsDisplay()
    }

    override func draw(_ rect:CGRect) {
        guard let raster, !palette.isEmpty else { return }
        let selected = palette.firstIndex(of:selection)
        for region in raster.numberRegions where region.radius >= 4 && region.area >= 60 {
            let point = CGPoint(x:CGFloat(region.x)+0.5,y:CGFloat(region.y)+0.5)
            guard visible.contains(point), !raster.isColored(region) else { continue }
            let number = region.number(paletteCount:palette.count)
            // Even the bold label must fit in the empty square, including a
            // gap for the antialias fringe and two logical screen points.
            let room = (CGFloat(region.radius)-1)*scale - 2
            guard room >= 5 else { continue }
            let size = min(19,Int(room * (number < 10 ? 1.39 : 1.25)))
            guard size >= 8 else { continue }
            let active = number-1 == selected
            let key = number*100 + size*2 + (active ? 1 : 0)
            if labels[key] == nil {
                labels[key] = NSAttributedString(string:String(number),attributes:[
                    .font:UIFont.monospacedDigitSystemFont(ofSize:CGFloat(size),weight:active ? .bold : .medium),
                    .foregroundColor:UIColor(white:active ? 0.04 : 0.37,alpha:1)
                ])
            }
            guard let label = labels[key] else { continue }
            let dims = label.size()
            guard max(dims.width,dims.height) <= 2*room else { continue }
            label.draw(at:CGPoint(x:(point.x-visible.minX)*scale-dims.width/2,
                                  y:(point.y-visible.minY)*scale-dims.height/2))
        }
    }
}
