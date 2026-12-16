import SwiftUI
import ImageIO

enum WallMode:String,CaseIterable { case swing = "Качнуть", place = "Перевесить", link = "Нить" }
struct WallCanvas:UIViewRepresentable {
    let board:Investigation
    let books:[Book]
    let mode:WallMode
    let night:Bool
    let light:Double
    let zoomID:UUID
    var placed:(WallObject)->Void
    var select:(WallObject)->Void
    var thread:(UUID,UUID)->Void
    var open:(WallObject)->Void
    func makeUIView(context:Context)->HangingWall { HangingWall(frame:.zero) }
    func updateUIView(_ uiView:HangingWall,context:Context){ uiView.configure(self) }
    static func dismantleUIView(_ uiView:HangingWall,coordinator:()){ uiView.sleep() }
}

final class HangingWall:UIView {
    private var config:WallCanvas?
    private var objects = [WallObject]()
    private var artwork = [UUID:UIImage]()
    private var motion = [UUID:HangingMotion]()
    private var chosen:UUID?
    private var held:Int?
    private var pending:CGPoint?
    private var start:CGPoint = .zero, origin:CGPoint = .zero
    private var oldAngle = 0.0, lastDrag = 0.0, last = 0.0
    private var zoom:CGFloat = 1, initialZoom:CGFloat = 1
    private var pan = CGPoint.zero
    private var timer:CADisplayLink?
    private var paths = [(UIBezierPath,ThreadLink)]()
    private var resting:UIImage?
    private var key = ""
    @MainActor private final class Relay:NSObject {
        weak var owner:HangingWall?
        @objc func tick(_ link:CADisplayLink) { if let owner { owner.advance(link.timestamp) } else { link.invalidate() } }
    }
    override init(frame:CGRect){
        super.init(frame:frame)
        clipsToBounds = true; isOpaque = true; contentMode = .redraw
        let single = UITapGestureRecognizer(target:self,action:#selector(tap(_:)))
        let double = UITapGestureRecognizer(target:self,action:#selector(openItem(_:)))
        double.numberOfTapsRequired = 2; single.require(toFail:double)
        let slide = UIPanGestureRecognizer(target:self,action:#selector(drag(_:)))
        slide.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target:self,action:#selector(scale(_:)))
        [single,double,slide,pinch].forEach { addGestureRecognizer($0) }
    }
    required init?(coder:NSCoder){ fatalError() }
    override func didMoveToWindow(){ super.didMoveToWindow(); if window == nil {sleep()} }
    func configure(_ next:WallCanvas) {
        if config?.mode != next.mode { chosen = nil; held = nil; pending = nil }
        if config?.board.id != next.board.id || config?.zoomID != next.zoomID {
            sleep(); zoom = 1; pan = .zero; motion.removeAll(); chosen=nil; held=nil; pending=nil
        }
        let newKey = next.board.items.map { $0.id.uuidString + $0.caption + ($0.imageID?.uuidString ?? "") }.joined() + String(next.books.count)
        config = next
        if held == nil { objects = next.board.items }
        if key != newKey {
            key = newKey; artwork.removeAll()
            for item in objects { artwork[item.id] = Self.art(item,books:next.books) }
        }
        setNeedsDisplay()
    }
    func sleep(){timer?.invalidate();timer=nil;last=0}
    private func startMoving(){
        guard timer == nil, window != nil else { return }
        let relay=Relay();relay.owner=self
        let display=CADisplayLink(target:relay,selector:#selector(Relay.tick(_:)))
        display.preferredFramesPerSecond=30;display.add(to:.main,forMode:.common);timer=display
    }
    private func advance(_ time:Double) {
        let dt = last == 0 ? 1/30.0 : time-last
        last = time
        var live = false
        for i in objects.indices where i != held {
            let id = objects[i].id
            guard var m=motion[id],m.awake else{continue}
            m.tick(dt,length:geometry(i).length)
            motion[id]=m
            if m.awake {live=true}
        }
        setNeedsDisplay()
        if !live { sleep() }
    }

    private struct Shape {
        var center:CGPoint
        var size:CGSize
        var angle:CGFloat
        var pivot:CGPoint
        var length:CGFloat
        func point(_ u:CGFloat,_ v:CGFloat)->CGPoint {
            let x = u*size.width,y = v*size.height
            return CGPoint(x:center.x+x*cos(angle)-y*sin(angle),y:center.y+x*sin(angle)+y*cos(angle))
        }
        func hit(_ p:CGPoint)->Bool {
            let x=p.x-center.x,y=p.y-center.y
            return abs(x*cos(angle)+y*sin(angle)) < size.width/2+3 && abs(y*cos(angle)-x*sin(angle)) < size.height/2+3
        }
    }
    private func geometry(_ i:Int)->Shape {
        let t=objects[i],book=t.kind=="Книга"
        let w = min(bounds.width*(book ? 0.245:0.285),bounds.height*(book ? 0.31:0.375))*t.size
        let h = w*(book ? 1.47:0.68)
        let length = book ? h/2+bounds.height*t.length : h*0.4
        let x=max(w/2+7,min(bounds.width-w/2-7,bounds.width*t.x))
        let y=max(max(h/2,length)+10,min(bounds.height-h/2-10,bounds.height*t.y))
        let a = motion[t.id]?.angle ?? 0
        let angle = a*0.92+[-0.056,0.041,0.081,-0.078,0.092][i%5]
        return Shape(center:CGPoint(x:x+length*sin(a),y:y-length+length*cos(a)),size:CGSize(width:w,height:h),angle:angle,
                     pivot:CGPoint(x:x,y:y-length),length:length)
    }
    private func world(_ p:CGPoint)->CGPoint { CGPoint(x:(p.x-pan.x)/zoom,y:(p.y-pan.y)/zoom) }
    private func hit(_ p:CGPoint) -> Int? { objects.indices.reversed().first {geometry($0).hit(p)} }
    private func clampPan(){
        pan.x=max(bounds.width*(1-zoom),min(0,pan.x));pan.y=max(bounds.height*(1-zoom),min(0,pan.y))
    }
    @objc private func scale(_ pinch:UIPinchGestureRecognizer){
        if pinch.state == .began {initialZoom=zoom}
        let p=pinch.location(in:self),center=world(p)
        zoom = min(3.2,max(1,initialZoom*pinch.scale))
        pan=CGPoint(x:p.x-center.x*zoom,y:p.y-center.y*zoom)
        clampPan();setNeedsDisplay()
    }
    @objc private func openItem(_ tap:UITapGestureRecognizer){
        if let n=hit(world(tap.location(in:self))) {config?.open(objects[n])}
    }
    @objc private func tap(_ tap:UITapGestureRecognizer){
        guard let config else{return}
        let p=world(tap.location(in:self))
        if config.mode != .link {
            for (path,link) in paths.reversed() {
                if path.cgPath.copy(strokingWithWidth:18/zoom,lineCap:.round,lineJoin:.round,miterLimit:2).contains(p){
                    config.thread(link.from,link.to);return
                }
            }
        }
        guard let n=hit(p) else { chosen=nil;setNeedsDisplay();return }
        if config.mode == .link {
            if let a=chosen, a != objects[n].id {chosen=nil;config.thread(a,objects[n].id)}
            else {chosen = chosen == objects[n].id ? nil : objects[n].id}
            setNeedsDisplay()
        } else { config.select(objects[n]) }
    }
    @objc private func drag(_ gesture:UIPanGestureRecognizer) {
        guard let config else{return}
        let pt=gesture.location(in:self),p=world(pt)
        switch gesture.state {
        case .began:
            let delta=gesture.translation(in:self)
            start=world(CGPoint(x:pt.x-delta.x,y:pt.y-delta.y))
            held=hit(start)
            if let n=held {
                let t=objects[n];origin = CGPoint(x:t.x,y:t.y)
                oldAngle=motion[t.id]?.angle ?? 0
                lastDrag=ProcessInfo.processInfo.systemUptime
                if config.mode == .link { chosen=t.id }
            } else { origin=pan }
        case .changed:
            guard let n=held,objects.indices.contains(n) else {
                let delta=gesture.translation(in:self);pan=CGPoint(x:origin.x+delta.x,y:origin.y+delta.y);clampPan();setNeedsDisplay();return
            }
            let t=objects[n], dx=p.x-start.x,dy=p.y-start.y
            switch config.mode {
            case .place:
                motion[t.id]=HangingMotion()
                objects[n].x=min(0.98,max(0.02,origin.x+dx/bounds.width))
                objects[n].y=min(0.98,max(0.02,origin.y+dy/bounds.height))
            case .swing:
                let now=ProcessInfo.processInfo.systemUptime
                let angle=min(0.85,max(-0.85,oldAngle+atan2(dx,max(24,geometry(n).length+dy*0.38))))
                let old=motion[t.id] ?? HangingMotion()
                let speed=min(2.6,max(-2.6,(angle-old.angle)/max(0.01,now-lastDrag)))
                motion[t.id]=HangingMotion(angle:angle,speed:old.speed*0.38+speed*0.62)
                lastDrag=now
            case .link: pending=p
            }
        case .ended,.cancelled,.failed:
            if let n=held,objects.indices.contains(n) {
                let t=objects[n]
                if config.mode == .place && gesture.state == .ended {config.placed(t)}
                else if config.mode == .place { objects=config.board.items }
                if config.mode == .link,let b=hit(p),n != b,gesture.state == .ended {config.thread(t.id,objects[b].id)}
                if UIAccessibility.isReduceMotionEnabled { motion[t.id]=HangingMotion() }
                else if ProcessInfo.processInfo.systemUptime-lastDrag>0.08 {motion[t.id]?.speed=0}
            }
            held=nil;pending=nil;chosen=nil;startMoving()
        default: break
        }
        setNeedsDisplay()
    }
    static func small(_ url:URL,limit:Int=560)->UIImage? {
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil) else{return nil}
        let opts=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:limit] as CFDictionary
        guard let cg=CGImageSourceCreateThumbnailAtIndex(source,0,opts) else{return nil}
        return UIImage(cgImage:cg)
    }
    private static func art(_ item:WallObject,books:[Book])->UIImage {
        let book = item.kind == "Книга"
        let size=CGSize(width:272,height:book ? 400:185)
        let fmt=UIGraphicsImageRendererFormat();fmt.scale=1.6
        let source = books.first { $0.id == item.bookID }
        let image = (book ? source?.displayCover : item.imageURL).flatMap { small($0) }
        return UIGraphicsImageRenderer(size:size,format:fmt).image { context in
            let cg=context.cgContext, rect=CGRect(origin:.zero,size:size)
            let colors=[0x213D46,0x842C30,0x9A6631,0x344335,0x39314A]
            let c=colors[Int(item.id.uuid.0)%colors.count]
            let bg = book ? UIColor(rgb:c) : UIColor(rgb:0xFEF1CC)
            let ink = UIColor(rgb:book ? 0xFFE0A6:0x533329)
            cg.setFillColor(bg.cgColor);cg.fill(rect)
            if book {
                if let image { image.draw(in:rect) }
                else {
                    cg.setStrokeColor(ink.cgColor);cg.setLineWidth(1.2)
                    cg.stroke(rect.insetBy(dx:16,dy:14));cg.stroke(rect.insetBy(dx:20,dy:18))
                    for j in 0..<18 {
                        let y=CGFloat(280+j*3);cg.move(to:CGPoint(x:39,y:y))
                        cg.addCurve(to:CGPoint(x:231,y:y-9),control1:CGPoint(x:120,y:y-41),control2:CGPoint(x:164,y:y+39));cg.strokePath()
                    }
                    cg.strokeEllipse(in:CGRect(x:113,y:211,width:48,height:48))
                    let paragraph=NSMutableParagraphStyle();paragraph.alignment = .center
                    let title=String(item.caption.prefix(82))
                    let font=UIFont(name:"Georgia-Bold",size:title.count>34 ? 20:28) ?? UIFont.boldSystemFont(ofSize:24)
                    (title as NSString).draw(in:CGRect(x:30,y:68,width:212,height:137),withAttributes:[.font:font,.foregroundColor:ink,.paragraphStyle:paragraph])
                    ((source?.author ?? "") as NSString).draw(in:CGRect(x:30,y:345,width:212,height:29),withAttributes:[.font:UIFont.systemFont(ofSize:13),.foregroundColor:ink,.paragraphStyle:paragraph])
                }
                cg.setFillColor(UIColor.black.withAlphaComponent(0.24).cgColor);cg.fill(CGRect(x:0,y:0,width:11,height:400))
                cg.setFillColor(UIColor.white.withAlphaComponent(0.25).cgColor);cg.fill(CGRect(x:11,y:0,width:2,height:400))
            } else if let image {
                let k=min(250/image.size.width,161/image.size.height)
                image.draw(in:CGRect(x:(272-image.size.width*k)/2,y:(185-image.size.height*k)/2,width:image.size.width*k,height:image.size.height*k))
            } else {
                for n in 1...6 { cg.setFillColor(UIColor(rgb:0x315778).withAlphaComponent(0.18).cgColor);cg.fill(CGRect(x:0,y:n*28,width:272,height:1)) }
                (item.kind.uppercased() as NSString).draw(at:CGPoint(x:19,y:12),withAttributes:[.font:UIFont.systemFont(ofSize:12,weight:.semibold),.foregroundColor:ink])
                let font = UIFont(name:"Georgia-Italic",size:21) ?? UIFont.italicSystemFont(ofSize:21)
                (item.caption as NSString).draw(in:rect.insetBy(dx:18,dy:35),withAttributes:[.font:font,.foregroundColor:ink])
            }
        }
    }
    override func draw(_ rect:CGRect){
        guard let config,let cg=UIGraphicsGetCurrentContext() else { return }
        let shades = config.night ? [0x9B7C58,0x514031,0x222029] : [0xFFF7D8,0xE2D3BA,0x827E86]
        let colors=shades.map { UIColor(rgb:$0).cgColor }
        let focus=CGPoint(x:bounds.width*config.light,y:bounds.height*0.23)
        if let gradient=CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:colors as CFArray,locations:[0,0.6,1]) {
            cg.drawRadialGradient(gradient,startCenter:focus,startRadius:5,endCenter:focus,endRadius:max(bounds.width,bounds.height)*0.82,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        }
        cg.translateBy(x:pan.x,y:pan.y);cg.scaleBy(x:zoom,y:zoom)
        let shapes=objects.indices.map { geometry($0) }
        let positions=Dictionary(uniqueKeysWithValues:objects.indices.map { (objects[$0].id,$0) })
        func pin(_ p:CGPoint,_ size:CGFloat=4){
            cg.setFillColor(UIColor(rgb:0x794721).cgColor)
            cg.fillEllipse(in:CGRect(x:p.x-size,y:p.y-size,width:size*2,height:size*2))
            cg.setFillColor(UIColor(rgb:0xF5CD80).cgColor)
            cg.fillEllipse(in:CGRect(x:p.x-size*0.5,y:p.y-size*0.87,width:size*1.25,height:size*1.25))
        }
        for i in objects.indices where objects[i].kind == "Книга" {
            let g=shapes[i],p=g.pivot
            cg.setLineWidth(1.45);cg.setStrokeColor(UIColor(rgb:0x574837).cgColor)
            for q in [CGPoint(x:p.x,y:0),g.point(-0.34,-0.46),g.point(0.34,-0.46)] {
                cg.move(to:p);cg.addLine(to:q);cg.strokePath()
            }
            pin(p,5)
        }
        for i in objects.indices {
            let obj=objects[i],g=shapes[i]
            cg.saveGState()
            cg.translateBy(x:g.center.x,y:g.center.y);cg.rotate(by:g.angle)
            let r=CGRect(x:-g.size.width/2,y:-g.size.height/2,width:g.size.width,height:g.size.height)
            let d=(obj.kind=="Книга" ? 1.0:0.6)*(1+abs(g.angle)*1.5+(held==i ? 0.35:0))
            cg.setShadow(offset:CGSize(width:(g.center.x-focus.x)*0.054*d,height:17*d),blur:14*d,color:UIColor.black.withAlphaComponent(0.42).cgColor)
            artwork[obj.id]?.draw(in:r)
            cg.setShadow(offset:.zero,blur:0,color:nil)
            if chosen == obj.id {cg.setStrokeColor(UIColor(rgb:0xB02722).cgColor);cg.setLineWidth(2);cg.stroke(r.insetBy(dx:-5,dy:-5))}
            cg.restoreGState()
            if obj.kind == "Книга" { pin(g.point(-0.34,-0.46),3);pin(g.point(0.34,-0.46),3) } else {pin(g.point(0,-0.4))}
        }
        paths.removeAll(keepingCapacity:true)
        func anchor(_ n:Int,_ p:CGPoint)->CGPoint {
            let g = shapes[n]
            return objects[n].kind == "Книга" ? g.point(p.x>g.center.x ? 0.43:-0.43,-0.395):g.point(0,-0.4)
        }
        func thread(_ a:CGPoint,_ b:CGPoint,_ type:Int)->UIBezierPath {
            let curve=UIBezierPath();curve.move(to:a)
            let sag = min(56,9+hypot(a.x-b.x,a.y-b.y)*0.062)
            curve.addQuadCurve(to:b,controlPoint:CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2+sag))
            let colors=[0xA12220,0xB78514,0x275286,0x2F704C,0x2C2022]
            cg.saveGState();cg.setShadow(offset:CGSize(width:-2,height:5),blur:2,color:UIColor.black.withAlphaComponent(0.29).cgColor)
            UIColor(rgb:colors[min(4,max(0,type))]).setStroke();curve.lineWidth=2.5;curve.stroke();cg.restoreGState()
            pin(a,5);pin(b,5);return curve
        }
        for link in config.board.threads {
            if let a=positions[link.from],let b=positions[link.to] {
                let path=thread(anchor(a,shapes[b].center),anchor(b,shapes[a].center),link.category)
                paths.append((path,link))
            }
        }
        if let pending,let n=held,shapes.indices.contains(n) { _ = thread(anchor(n,pending),pending,0) }
    }
}
extension UIColor {
    convenience init(rgb:Int) { self.init(red:CGFloat(rgb>>16&255)/255,green:CGFloat(rgb>>8&255)/255,blue:CGFloat(rgb&255)/255,alpha:1) }
}
