import SwiftUI
import UIKit

enum MindPalette {
    private static let rgb: [Int] = [0x94BCFF,0xCEACFF,0xF5C788,0x7FE2D9,0xFA9BB2,0xAEDD92,0xFFE6A5,0xFAAA82]
    static let colors: [UIColor] = rgb.map { (n: Int) -> UIColor in
        let red = CGFloat(n >> 16) / 255.0
        let green = CGFloat((n >> 8) & 255) / 255.0
        let blue = CGFloat(n & 255) / 255.0
        return UIColor(red:red, green:green,blue:blue,alpha:1)
    }
    static func color(_ n: Int) -> UIColor { colors[colors.indices.contains(n) ? n : 0] }
    static func swatch(_ n: Int) -> Color { InkMode.active ? .primary : Color(uiColor:color(n)) }
}

extension MindLayout {
    var canvas: UIColor {
        let v = background
        return UIColor(red:CGFloat(v >> 16)/255, green:CGFloat((v >> 8) & 255)/255, blue:CGFloat(v & 255)/255, alpha:1)
    }
    var surface: Color { InkMode.active ? Color(white:0.958) : Color(uiColor:canvas) }
    var textColor: Color { dark && !InkMode.active ? .white : .black }
    var accent: Color {
        if InkMode.active { return .black }
        return dark ? Color(red:0.72,green:0.62,blue:1) : Color(red:0.33,green:0.21,blue:0.66)
    }
}

struct MindMap: UIViewRepresentable {
    let cloud: MindCloud
    let motion: MindDynamics
    let revision: UUID
    let options: MindLayout
    let selected: UUID?
    let count: Int
    let reset: Int
    let ink: Bool
    var choose: (UUID?) -> Void
    var edit: (UUID) -> Void
    var pin: (UUID,SIMD3<Float>) -> Void
    var save: (UUID,[UUID:SIMD3<Float>]) -> Void

    static func dismantleUIView(_ ui: OrbitView, coordinator: ()) { ui.suspend() }

    func makeUIView(context: Context) -> OrbitView { OrbitView() }
    func updateUIView(_ ui: OrbitView, context: Context) {
        ui.receive(self)
    }
}

@MainActor private final class OrbitClock: NSObject {
    weak var owner: OrbitView?
    @objc func advance(_ link: CADisplayLink) {
        guard let owner else { link.invalidate(); return }
        owner.advance(link)
    }
}

final class OrbitView: UIView, UIGestureRecognizerDelegate {
    private var scene: MindMap?
    private var cloud = MindCloud()
    private var camera = MindCamera()
    private var locations = [SIMD3<Float>]()
    private var drawn = [Int]()
    private var selected = -1
    private var moving: Int? { scene?.motion.held }
    private var startTarget: UUID?
    private var tapTarget: UUID?
    private var multiTouch = false
    private var displayLink: CADisplayLink?
    private var timeCredit: Double = 0
    private var dirty = false
    private var pinMoved = false
    private var unit: Float { max(1,Float(min(bounds.width,bounds.height))*0.405) }
    private var activeCount: Int { min(cloud.points.count,scene?.count ?? 0) }
    private var simplified = false
    private let lowPower = ProcessInfo.processInfo.physicalMemory < 4_000_000_000
    private var useInk: Bool { scene?.ink ?? false }
    override init(frame: CGRect) {
        super.init(frame:frame)
        clipsToBounds = true; isOpaque = true; isMultipleTouchEnabled = true
        contentMode = .redraw
        let single = UITapGestureRecognizer(target:self,action:#selector(tap(_:)))
        let double = UITapGestureRecognizer(target:self,action:#selector(tap(_:)))
        double.numberOfTapsRequired = 2
        single.require(toFail:double)
        let drag = UIPanGestureRecognizer(target:self,action:#selector(pan(_:)))
        let pinch = UIPinchGestureRecognizer(target:self,action:#selector(scale(_:)))
        single.delegate = self
        double.delegate = self
        drag.delegate = self
        single.require(toFail:drag)
        double.require(toFail:drag)
        pinch.delegate = self
        for g in [single,double,drag,pinch] as [UIGestureRecognizer] { addGestureRecognizer(g) }
        accessibilityLabel = "Объёмная карта. Список записей доступен в разделе «База»."
    }
    required init?(coder: NSCoder) { fatalError() }

    func receive(_ state: MindMap) {
        let changed = state.revision != scene?.revision
        let physics = scene.map {
            $0.options.forces != state.options.forces || $0.options.attraction != state.options.attraction ||
            $0.options.gravity != state.options.gravity || $0.options.spread != state.options.spread ||
            $0.options.spacing != state.options.spacing
        } ?? false
        if changed {
            if cloud.spaceID != state.cloud.spaceID { suspend() }
            cloud = state.cloud
            state.motion.install(cloud)
            locations = Array(repeating:.zero,count:cloud.points.count)
            drawn.removeAll(keepingCapacity:true)
        }
        if changed || state.selected != scene?.selected {
            selected = cloud.points.firstIndex { $0.id == state.selected } ?? -1
        }
        if state.reset != scene?.reset {
            camera = MindCamera()
            if selected >= 0 { camera.focus = state.motion.positions[selected] }
        }
        let redraw = changed || scene?.selected != state.selected || scene?.options != state.options ||
            scene?.count != state.count || scene?.reset != state.reset || scene?.ink != state.ink
        let countChanged = state.count != scene?.count
        scene = state
        if let i = moving, i >= activeCount { endDrag() }
        if physics || countChanged {
            if physics && state.options.forces && activeCount > 0 {
                state.motion.wake()
                dirty = true
                animate()
            } else if !state.options.forces || countChanged {
                state.motion.stop()
                stopClock()
                persist()
            }
        }
        if redraw { setNeedsDisplay() }
    }

    private func persist() {
        guard dirty, moving == nil, let scene, let id = cloud.spaceID else { return }
        dirty = false
        let snapshot = scene.motion.snapshot(), save = scene.save
        DispatchQueue.main.async { save(id,snapshot) }
    }
    private func stopClock() {
        displayLink?.invalidate()
        displayLink = nil
        timeCredit = 0
    }
    fileprivate func suspend() {
        stopClock()
        endDrag()
        scene?.motion.stop()
        persist()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { suspend() }
    }
    private func animate() {
        guard displayLink == nil, window != nil, let scene, scene.motion.remaining > 0 else { return }
        let target = OrbitClock()
        target.owner = self
        let link = CADisplayLink(target:target,selector:#selector(OrbitClock.advance(_:)))
        link.preferredFramesPerSecond = useInk || activeCount > 1000 ? 30 : 60
        link.add(to:.main,forMode:.common)
        displayLink = link
    }
    fileprivate func advance(_ link: CADisplayLink) {
        guard let scene else { stopClock(); return }
        // Fixed steps keep the same damping on 60 Hz and ProMotion displays.
        timeCredit += min(3,max(0,(link.targetTimestamp - link.timestamp)*60))
        while timeCredit >= 0.999 && scene.motion.remaining > 0 {
            timeCredit -= 1
            scene.motion.tick(scene.options,camera:camera,count:activeCount)
        }
        if scene.motion.remaining == 0 { stopClock(); persist() }
        setNeedsDisplay()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let pan = gestureRecognizer as? UIPanGestureRecognizer, pan.numberOfTouches == 0 {
            // Hit-test before UIKit's pan threshold is crossed, even during settling.
            startTarget = target(at:touch.location(in:self))
        } else if gestureRecognizer is UITapGestureRecognizer {
            tapTarget = target(at:touch.location(in:self))
        }
        return true
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (other is UIPanGestureRecognizer && gestureRecognizer is UIPinchGestureRecognizer) ||
        (gestureRecognizer is UIPanGestureRecognizer && other is UIPinchGestureRecognizer)
    }
    private func distance(_ point: CGPoint, _ i: Int) -> CGFloat {
        let v = locations[i]
        return hypot(point.x - CGFloat(v.x),point.y - CGFloat(v.y))
    }
    private func hit(_ p: CGPoint) -> Int? {
        var best: Int?, threshold: CGFloat = 24
        for i in drawn where i < activeCount {
            let r = distance(p,i)
            if r < threshold { best = i; threshold = r }
        }
        return best
    }
    private func target(at point: CGPoint) -> UUID? {
        hit(point).map { cloud.points[$0].id }
    }
    @objc private func tap(_ g: UITapGestureRecognizer) {
        if let id = tapTarget, cloud.points.prefix(activeCount).contains(where:{ $0.id == id }) {
            if g.numberOfTapsRequired == 2 { scene?.edit(id) } else { scene?.choose(id) }
        } else if g.numberOfTapsRequired == 2 { camera = MindCamera(); setNeedsDisplay() }
        else { scene?.choose(nil) }
    }
    private func beginDrag(_ id: UUID?) {
        guard let id, let i = cloud.points.firstIndex(where:{ $0.id == id }), i < activeCount else { return }
        scene?.motion.grab(i)
        pinMoved = false
    }
    private func drag(by d: CGPoint) {
        guard let scene, let i = moving, i < activeCount, d != .zero else { return }
        let offset = SIMD2<Float>(Float(d.x),Float(d.y)) / unit
        let target = camera.move(scene.motion.positions[i],by:offset)
        scene.motion.drag(to:target,forces:scene.options.forces,count:activeCount)
        pinMoved = cloud.points[i].fixed
        dirty = true
        animate()
    }
    private func endDrag() {
        guard let scene, let i = moving else { return }
        let id = cloud.points[i].id, point = scene.motion.positions[i]
        scene.motion.release()
        if pinMoved {
            pinMoved = false
            let savePin = scene.pin
            DispatchQueue.main.async { savePin(id,point) }
        }
        if displayLink == nil { persist() }
        setNeedsDisplay()
    }
    private func panStep(_ state: UIGestureRecognizer.State, touches: Int, by d: CGPoint) {
        if state == .began {
            multiTouch = touches > 1
            if !multiTouch { beginDrag(startTarget) }
        }
        if touches > 1 {
            multiTouch = true
            endDrag()
        }
        simplified = state == .began || state == .changed
        if simplified || state == .ended {
            if multiTouch {
                if touches >= 2 { camera.shift += SIMD2<Float>(Float(d.x),Float(d.y)) / unit }
            } else if moving != nil {
                drag(by:d)
            } else {
                camera.yaw += Float(d.x)*0.007
                camera.pitch = max(-1.54,min(1.54,camera.pitch - Float(d.y)*0.007))
            }
        }
        if !simplified {
            endDrag()
            startTarget = nil
            multiTouch = false
        }
        setNeedsDisplay()
    }
    @objc private func pan(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in:self)
        if g.state == .began && startTarget == nil && g.numberOfTouches == 1 {
            let p = g.location(in:self)
            startTarget = target(at:CGPoint(x:p.x-d.x,y:p.y-d.y))
        }
        g.setTranslation(.zero,in:self)
        panStep(g.state,touches:g.numberOfTouches,by:d)
    }
    @objc private func scale(_ g: UIPinchGestureRecognizer) {
        if g.state == .began { multiTouch = true; endDrag() }
        let p = g.location(in:self)
        let anchor = SIMD2<Float>(Float(p.x-bounds.midX),Float(p.y-bounds.midY)) / unit
        let zoom = max(0.13,min(28,camera.zoom * Float(g.scale)))
        camera.shift = anchor - (anchor - camera.shift) * (zoom / camera.zoom)
        camera.zoom = zoom; g.scale = 1; simplified = g.state == .changed
        setNeedsDisplay()
    }
    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let scene, !bounds.isEmpty else { return }
        let canvas = useInk ? UIColor(white:0.958,alpha:1) : scene.options.canvas
        let base: UIColor = useInk || !scene.options.dark ? .black : .white
        canvas.setFill()
        ctx.fill(bounds)
        let n = activeCount
        let selected = moving ?? self.selected
        drawn.removeAll(keepingCapacity:true)
        guard n > 0 else { return }
        let compact = n > (lowPower ? 320 : 750) || ((simplified || displayLink != nil) && n > 100)
        let density = max(1,Int(min(12,camera.zoom * camera.zoom)))
        let stride = compact ? max(1,n/((lowPower ? 750 : 1500)*density)) : 1
        let center = SIMD2<Float>(Float(bounds.midX),Float(bounds.midY))
        let factor = unit
        for i in 0..<n {
            var v = camera.project(scene.motion.positions[i])
            v.x = v.x*factor + center.x; v.y = v.y*factor + center.y
            locations[i] = v
        }
        func point(_ i: Int) -> CGPoint { .init(x:CGFloat(locations[i].x),y:CGFloat(locations[i].y)) }
        let regular = CGMutablePath(), active = CGMutablePath()
        var neighbors = Set<Int>()
        let stems = CGMutablePath()
        var budget = compact ? (lowPower ? 1450 : 3100) : 4800
        for pair in cloud.lines where pair.x < n && pair.y < n {
            let near = pair.x == selected || pair.y == selected
            if near { neighbors.insert(pair.x); neighbors.insert(pair.y) }
            else if budget <= 0 || (pair.x % stride != 0 && pair.y % stride != 0) { continue }
            let a = point(pair.x), b = point(pair.y)
            if !bounds.intersects(CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(b.x-a.x)+1,height:abs(b.y-a.y)+1)) { continue }
            budget -= 1
            let branch = cloud.points[pair.y].host == pair.x
            let path = branch ? stems : (near ? active : regular)
            path.move(to:a); path.addLine(to:b)
            if scene.options.arrows && !branch && (near || !compact) {
                let angle = atan2(b.y-a.y,b.x-a.x)
                let end = CGPoint(x:b.x-cos(angle)*12,y:b.y-sin(angle)*12)
                for t in [angle-0.48,angle+0.48] {
                    path.move(to:end); path.addLine(to:CGPoint(x:end.x-6*cos(t),y:end.y-6*sin(t)))
                }
            }
        }
        ctx.setLineWidth(CGFloat(scene.options.width)*(useInk ? 1.1 : 0.86))
        ctx.setStrokeColor(base.withAlphaComponent(useInk ? 0.45 : (selected < 0 ? 0.22 : 0.115)).cgColor)
        ctx.addPath(regular); ctx.strokePath()
        ctx.setStrokeColor(base.withAlphaComponent(0.56).cgColor)
        ctx.setLineWidth(CGFloat(scene.options.width)*1.05)
        ctx.addPath(active); ctx.strokePath()
        ctx.setLineWidth(CGFloat(scene.options.width)*1.15)
        ctx.setStrokeColor(base.withAlphaComponent(0.47).cgColor)
        ctx.addPath(stems); ctx.strokePath()

        var labels = [(Int,CGFloat)]()
        // Reserve the projected node centres before placing any labels. Keep queries
        // local even if many thousands of points are present in world space.
        let cell: CGFloat = 48
        let columns = max(1,Int(bounds.width / cell)+2)
        var discs = [Int:[CGRect]]()
        func bucket(_ p: CGPoint) -> Int { Int(p.y/cell)*columns + Int(p.x/cell) }
        func coversNode(_ frame: CGRect) -> Bool {
            let span = frame.insetBy(dx:-19,dy:-19)
            for row in Int(span.minY / cell)...Int(span.maxY / cell) {
                for col in Int(span.minX / cell)...Int(span.maxX / cell) {
                    if discs[row*columns+col]?.contains(where:{ $0.intersects(frame) }) == true { return true }
                }
            }
            return false
        }
        let visible = bounds.insetBy(dx:-10,dy:-10)
        for i in 0..<n {
            let highlight = i == selected
            let v = cloud.points[i]
            let sameTree = selected >= 0 && v.root == cloud.points[selected].root
            let near = neighbors.contains(i) || sameTree
            if !highlight && !near && i%stride != 0 { continue }
            let p = point(i)
            if !visible.contains(p) { continue }
            drawn.append(i)
            let size = CGFloat(scene.options.size)*min(1.7,max(0.52,CGFloat(locations[i].z).squareRoot()))
            let satellite = v.host.map { $0 < n } ?? false
            let baseRadius: CGFloat = (compact && n > 350 ? 2.3 : 6.4) + min(6,sqrt(CGFloat(v.degree)))
            let mainRadius: CGFloat = v.children > 0 ? (highlight ? 12 : 9.5) : (highlight ? 8.5 : baseRadius)
            let r = (satellite ? (highlight ? 5.7 : 4.0) : mainRadius)*size
            let area = CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r)
            if scene.options.labels || selected >= 0 { discs[bucket(p),default:[]].append(area.insetBy(dx:-2,dy:-2)) }
            let faded = selected >= 0 && !highlight && !near
            // Opaque discs mask the links passing through the node.
            let intensity: CGFloat = highlight ? 1 : (faded ? 0.36 : (useInk ? 1 : 0.69))
            ctx.setFillColor(canvas.cgColor)
            ctx.fillEllipse(in:area)
            ctx.setFillColor(base.withAlphaComponent(intensity).cgColor)
            ctx.fillEllipse(in:area)
            if moving == i {
                ctx.setStrokeColor(base.withAlphaComponent(0.55).cgColor)
                ctx.setLineWidth(1.4)
                ctx.strokeEllipse(in:area.insetBy(dx:-7,dy:-7))
            }
            if v.fixed && !satellite {
                ctx.setStrokeColor(base.withAlphaComponent(0.7).cgColor)
                ctx.setLineWidth(0.8)
                ctx.strokeEllipse(in:area.insetBy(dx:-3,dy:-3))
            }
            if satellite && !sameTree && camera.zoom < 1.65 { continue }
            if highlight || (scene.options.labels && !faded && labels.count < 150) { labels.append((i,r)) }
        }
        var used = [CGRect]()
        let safe = bounds.insetBy(dx:12,dy:12)
        let priority = labels.sorted { a,b in
            if a.0 == selected { return b.0 != selected }
            return b.0 != selected && a.1 > b.1
        }
        for (i,r) in priority {
            if used.count >= (compact ? 14 : 42) && i != selected { continue }
            let p = point(i)
            var title = cloud.points[i].name as NSString
            let attrs: [NSAttributedString.Key:Any] = [.font:UIFont.systemFont(ofSize:i == selected ? 15 : 13,weight:i == selected ? .semibold : .regular),
                .foregroundColor:base.withAlphaComponent(i == selected || useInk ? 1 : 0.87)]
            if i == selected, title.size(withAttributes:attrs).width > safe.width-16 {
                var prefix = cloud.points[i].name
                repeat {
                    prefix.removeLast()
                    title = (prefix+"…") as NSString
                } while !prefix.isEmpty && title.size(withAttributes:attrs).width > safe.width-16
            }
            let sz = title.size(withAttributes:attrs)
            let dy = r + 8, dx = r + 11
            var origins = [
                CGPoint(x:p.x-sz.width/2,y:p.y+dy),
                CGPoint(x:p.x-sz.width/2,y:p.y-dy-sz.height),
                CGPoint(x:p.x+dx,y:p.y-sz.height/2),
                CGPoint(x:p.x-dx-sz.width,y:p.y-sz.height/2)
            ]
            if i == selected {
                let x = max(safe.minX+7,min(safe.maxX-sz.width-7,p.x-sz.width/2))
                for step in [0,14,30,46,62,78] {
                    let offset = dy+CGFloat(step)
                    origins.append(CGPoint(x:x,y:p.y+offset))
                    origins.append(CGPoint(x:x,y:p.y-offset-sz.height))
                }
            }
            var chosen: CGRect?
            for origin in origins {
                let box = CGRect(origin:origin,size:sz)
                let margin = box.insetBy(dx:-6,dy:-3)
                if safe.contains(margin) && !used.contains(where:{$0.intersects(margin)}) && !coversNode(margin) {
                    chosen = box
                    break
                }
            }
            if i == selected, chosen == nil, safe.width > sz.width+15, safe.height > sz.height*3 {
                let y = p.y < safe.midY ? safe.maxY-sz.height-6 : safe.minY+6
                chosen = CGRect(x:safe.midX-sz.width/2,y:y,width:sz.width,height:sz.height)
            }
            guard let box = chosen else { continue }
            let pill = box.insetBy(dx:-5,dy:-2)
            canvas.setFill()
            UIBezierPath(roundedRect:pill,cornerRadius:5).fill()
            title.draw(at:box.origin,withAttributes:attrs); used.append(pill)
        }
    }
}

#if INK_CHECK && targetEnvironment(simulator)
extension OrbitView {
    // Drive the same hit-testing, pan states and display link as the live view.
    func checkDrag(_ id: UUID) async throws {
        guard let scene, let i = cloud.points.firstIndex(where:{ $0.id == id }),
              let child = cloud.branches.first(where:{ cloud.points[$0].host == i }) else {
            preconditionFailure("Missing test cluster")
        }
        let start = locations[i]
        let origin = CGPoint(x:CGFloat(start.x),y:CGFloat(start.y))
        let dx: CGFloat = origin.x < bounds.midX ? 116 : -116
        let dy: CGFloat = origin.y < bounds.midY ? 63 : -63
        startTarget = target(at:origin)
        precondition(startTarget == id)
        let before = scene.motion.positions[child]
        let yaw = camera.yaw
        panStep(.began,touches:1,by:CGPoint(x:dx*0.25,y:dy*0.25))
        panStep(.changed,touches:1,by:CGPoint(x:dx*0.75,y:dy*0.75))
        precondition(moving == i && camera.yaw == yaw)
        let grabbed = scene.motion.positions[i]
        try await Task.sleep(for:.milliseconds(500))
        precondition(scene.motion.positions[child] != before && scene.motion.positions[i] == grabbed)
        precondition(abs(CGFloat(locations[i].x)-origin.x-dx) < 1 && abs(CGFloat(locations[i].y)-origin.y-dy) < 1)
    }
    func checkRelease() {
        panStep(.ended,touches:0,by:.zero)
        precondition(moving == nil)
    }
}
#endif
