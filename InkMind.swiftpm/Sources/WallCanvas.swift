import SwiftUI
import ImageIO

enum WallMode:String,CaseIterable { case swing = "Качнуть", place = "Перевесить", link = "Нить" }
@MainActor final class WallZoom:ObservableObject {
    weak var canvas:HangingWall?
    @Published var percent=100
}

struct WallCanvas:UIViewRepresentable {
    let board:Investigation
    let books:[Book]
    let mode:WallMode
    let night:Bool
    let light:Double
    let controller:WallZoom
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
    private var artKeys = [UUID:String]()
    private var previousSize=CGSize.zero
    private var needsFit=true
    private var pinchAnchor=CGPoint.zero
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
        if config?.board.id != next.board.id {
            sleep(); zoom=1; pan = .zero; motion.removeAll(); chosen=nil; held=nil; pending=nil
            needsFit=true
        }
        next.controller.canvas=self
        config=next
        if held == nil {objects=next.board.items}
        let ids=Set(objects.map(\.id))
        artwork=artwork.filter{ids.contains($0.key)}
        artKeys=artKeys.filter{ids.contains($0.key)}
        motion=motion.filter{ids.contains($0.key)}
        for item in objects {
            let path=next.books.first(where:{$0.id==item.bookID})?.displayCover.path ?? ""
            let key=[item.kind,item.caption,item.imageID?.uuidString ?? "",String(item.stickerColor ?? 0),path].joined(separator:"\n")
            if artKeys[item.id] != key {
                artwork[item.id]=Self.art(item,books:next.books)
                artKeys[item.id]=key
            }
        }
        if needsFit {setNeedsLayout()}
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
        let x=bounds.width*t.x,y=bounds.height*t.y
        let a = motion[t.id]?.angle ?? 0
        let angle = a*0.92+[-0.056,0.041,0.081,-0.078,0.092][i%5]
        return Shape(center:CGPoint(x:x+length*sin(a),y:y-length+length*cos(a)),size:CGSize(width:w,height:h),angle:angle,
                     pivot:CGPoint(x:x,y:y-length),length:length)
    }
    private func world(_ p:CGPoint)->CGPoint { CGPoint(x:(p.x-pan.x)/zoom,y:(p.y-pan.y)/zoom) }
    private func hit(_ p:CGPoint) -> Int? { objects.indices.reversed().first {geometry($0).hit(p)} }
    private func clampPan(){
        pan.x=WallSpace.pan(pan.x,dimension:bounds.width,zoom:zoom)
        pan.y=WallSpace.pan(pan.y,dimension:bounds.height,zoom:zoom)
    }
    private var middle:CGPoint {CGPoint(x:bounds.midX,y:bounds.midY)}
    var insertion:CGRect {
        let c=world(middle)
        let factor=1/max(1,zoom)
        return CGRect(x:c.x/max(1,bounds.width)-factor/2,y:c.y/max(1,bounds.height)-factor/2,width:factor,height:factor)
    }
    override func layoutSubviews(){
        super.layoutSubviews()
        guard bounds.width>0,bounds.height>0,config != nil else{return}
        if needsFit {fitAll()}
        else if previousSize != bounds.size,previousSize.width>0,previousSize.height>0 {
            pan.x *= bounds.width/previousSize.width
            pan.y *= bounds.height/previousSize.height
            clampPan();setNeedsDisplay()
        }
        previousSize=bounds.size
    }
    func fitAll(){
        guard bounds.width>0,bounds.height>0 else{return}
        needsFit=false
        var region=CGRect.null
        for i in objects.indices {
            let g=geometry(i)
            for x:CGFloat in [-0.5,0.5] {
                for y:CGFloat in [-0.5,0.5] {
                    region=region.union(CGRect(origin:g.point(x,y),size:.zero))
                }
            }
            region=region.union(CGRect(origin:g.pivot,size:.zero))
        }
        let center=region.isNull ? middle:CGPoint(x:region.midX,y:region.midY)
        changeZoom(WallSpace.fit(region,in:bounds.size),anchor:center,to:middle)
    }
    func magnify(_ factor:CGFloat){setZoom(zoom*factor)}
    func setZoom(_ n:CGFloat){changeZoom(n,anchor:world(middle),to:middle)}
    private func changeZoom(_ value:CGFloat,anchor:CGPoint,to p:CGPoint) {
        zoom=WallSpace.clamp(value)
        pan=CGPoint(x:p.x-anchor.x*zoom,y:p.y-anchor.y*zoom)
        clampPan();setNeedsDisplay()
        let percent=Int((zoom*100).rounded())
        if config?.controller.percent != percent {
            DispatchQueue.main.async{[weak self] in
                guard let self,let controller=self.config?.controller,controller.canvas === self else{return}
                let latest=Int((self.zoom*100).rounded())
                if latest != controller.percent {controller.percent=latest}
            }
        }
    }
    @objc private func scale(_ pinch:UIPinchGestureRecognizer){
        let p=pinch.location(in:self)
        if pinch.state == .began {initialZoom=zoom;pinchAnchor=world(p)}
        if pinch.state == .began || pinch.state == .changed {
            changeZoom(initialZoom*pinch.scale,anchor:pinchAnchor,to:p)
        }
    }
    @objc private func openItem(_ tap:UITapGestureRecognizer){
        if let n=hit(world(tap.location(in:self))) {config?.open(objects[n])}
    }
    @objc private func tap(_ tap:UITapGestureRecognizer){
        guard let config else{return}
        let p=world(tap.location(in:self))
        if config.mode != .link,hit(p)==nil {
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
                objects[n].x=WallSpace.position(origin.x+dx/bounds.width)
                objects[n].y=WallSpace.position(origin.y+dy/bounds.height)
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
            if !book {
                WallArtwork.draw(item,image:image,in:cg)
                return
            }
            let colors=[0x213D46,0x842C30,0x9A6631,0x344335,0x39314A]
            let c=colors[Int(item.id.uuid.0)%colors.count]
            let bg=UIColor(rgb:c)
            let ink=UIColor(rgb:0xFFE0A6)
            cg.setFillColor(bg.cgColor);cg.fill(rect)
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
        let lit=world(focus)
        if zoom<0.92 {
            let spacing:CGFloat=zoom<0.3 ? 250:92
            let a=world(.zero),b=world(CGPoint(x:bounds.width,y:bounds.height))
            cg.setFillColor(UIColor.black.withAlphaComponent(0.15).cgColor)
            for x in stride(from:floor(a.x/spacing)*spacing,through:b.x,by:spacing){
                for y in stride(from:floor(a.y/spacing)*spacing,through:b.y,by:spacing){
                    cg.fillEllipse(in:CGRect(x:x,y:y,width:1.55/zoom,height:1.55/zoom))
                }
            }
        }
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
            for q in [g.point(-0.34,-0.46),g.point(0.34,-0.46)] {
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
            cg.setShadow(offset:CGSize(width:max(-27,min(27,(g.center.x-lit.x)*0.054))*d*min(1,zoom),height:17*d*min(1,zoom)),blur:14*d*min(1,zoom),color:UIColor.black.withAlphaComponent(0.42).cgColor)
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
            UIColor(rgb:colors[min(4,max(0,type))]).setStroke();curve.lineWidth=max(2.5,1.15/zoom);curve.stroke();cg.restoreGState()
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

// Render a card only when its content changes. Motion and zoom reuse the image.
enum WallArtwork {
    static let colors=[0xFFE783,0xF9AEA0,0xB9DFC0,0xACD8EF,0xD6BCE8,0xFFC583,0xF5BACF,0xFFF9E5]
    static let names=["Лимон","Коралл","Мята","Небо","Сирень","Абрикос","Роза","Молоко"]
    @MainActor static func draw(_ item:WallObject,image:UIImage?,in cg:CGContext){
        let dark=UIColor(rgb:0x302A25),red=UIColor(rgb:0xA12226)
        let serif=UIFont(name:"Georgia",size:21) ?? .systemFont(ofSize:21)
        func fill(_ color:Int,_ rect:CGRect) {
            UIColor(rgb:color).setFill();cg.fill(rect)
        }
        func label(_ text:String,_ rect:CGRect,_ face:UIFont,_ color:UIColor,_ centered:Bool=false) {
            let style=NSMutableParagraphStyle()
            style.alignment=centered ? .center:.left
            style.lineBreakMode = .byTruncatingTail
            let attrs:[NSAttributedString.Key:Any]=[.font:face,.paragraphStyle:style,.foregroundColor:color]
            (String(text.prefix(240)) as NSString).draw(with:rect,options:[.usesLineFragmentOrigin,.truncatesLastVisibleLine],attributes:attrs,context:nil)
        }
        func tag(_ color:UIColor,_ x:CGFloat=18,_ y:CGFloat=13){
            label(item.kind.uppercased(),CGRect(x:x,y:y,width:111,height:18),.monospacedSystemFont(ofSize:13,weight:.bold),color)
        }
        func polygon(_ points:[CGPoint],_ color:UIColor) {
            cg.setFillColor(color.cgColor);cg.addLines(between:points);cg.closePath();cg.fillPath()
        }
        let full=CGRect(x:0,y:0,width:272,height:185)
        switch item.kind {
        case "Мысль":
            let cloud=UIColor(rgb:0xFFFCF1)
            cloud.setFill()
            for rect in [CGRect(x:2,y:44,width:108,height:95),CGRect(x:40,y:20,width:85,height:96),
                         CGRect(x:87,y:1,width:109,height:116),CGRect(x:159,y:21,width:87,height:84),
                         CGRect(x:179,y:49,width:91,height:90),CGRect(x:47,y:71,width:190,height:87),
                         CGRect(x:40,y:86,width:91,height:66),CGRect(x:47,y:148,width:25,height:19),
                         CGRect(x:30,y:172,width:14,height:11)] {cg.fillEllipse(in:rect)}
            fill(0xFFFCF1,CGRect(x:44,y:53,width:180,height:75))
            label(item.caption,CGRect(x:35,y:48,width:202,height:87),InkSheet.penFont(item.caption.count>33 ? 18:24),dark,true)
        case "Персонаж":
            fill(0xF2E6D0,full);fill(0xA12226,CGRect(x:0,y:0,width:6,height:185))
            tag(red,18,19)
            // Fedora, hat band, and dark red spectacles.
            polygon([CGPoint(x:202,y:37),CGPoint(x:211,y:11),CGPoint(x:223,y:15),CGPoint(x:237,y:10),CGPoint(x:247,y:37)],red)
            fill(0xF2E6D0,CGRect(x:206,y:29,width:36,height:4))
            red.setFill();cg.fillEllipse(in:CGRect(x:191,y:34,width:66,height:7))
            for x in [206,228] {cg.fillEllipse(in:CGRect(x:x,y:44,width:16,height:14))}
            fill(0xA12226,CGRect(x:219,y:48,width:12,height:3))
            fill(0xC6AF91,CGRect(x:18,y:67,width:234,height:1))
            label(item.caption,CGRect(x:18,y:79,width:234,height:92),.monospacedSystemFont(ofSize:19,weight:.medium),dark)
        case "Гипотеза":
            fill(0x26485D,full)
            let pale=UIColor(rgb:0xDEF3FF)
            cg.saveGState();cg.setStrokeColor(pale.cgColor);cg.setLineDash(phase:0,lengths:[5,4])
            cg.stroke(full.insetBy(dx:7,dy:7));cg.restoreGState()
            tag(pale,18,19)
            label("?",CGRect(x:223,y:12,width:40,height:44),.systemFont(ofSize:33,weight:.light),pale)
            label(item.caption,CGRect(x:20,y:53,width:232,height:114),serif,pale)
        case "Место":
            fill(0xDEE7D6,full)
            for x in stride(from:0,to:272,by:24){fill(0xC3D0C2,CGRect(x:x,y:0,width:1,height:185))}
            for y in stride(from:0,to:185,by:24){fill(0xC3D0C2,CGRect(x:0,y:y,width:272,height:1))}
            tag(UIColor(rgb:0x28594C),17,20)
            UIImage(systemName:"mappin.and.ellipse")?.withTintColor(red,renderingMode:.alwaysOriginal).draw(in:CGRect(x:221,y:12,width:31,height:37))
            label(item.caption,CGRect(x:18,y:58,width:236,height:111),serif,dark)
        case "Цитата":
            fill(0xFFF6DE,full);fill(0xAB7439,CGRect(x:16,y:42,width:3,height:125))
            label("“",CGRect(x:19,y:2,width:47,height:47),serif.withSize(49),red)
            let italic=UIFont(name:"Georgia-Italic",size:item.caption.count>90 ? 17:20) ?? serif
            label(item.caption,CGRect(x:31,y:39,width:221,height:131),italic,dark)
        case "Стикер":
            let n=item.stickerColor ?? 0
            let color=UIColor(rgb:colors[colors.indices.contains(n) ? n:0])
            polygon([.zero,CGPoint(x:272,y:0),CGPoint(x:272,y:152),CGPoint(x:239,y:185),CGPoint(x:0,y:185)],color)
            UIColor.black.withAlphaComponent(0.055).setFill();cg.fill(CGRect(x:0,y:0,width:272,height:29))
            polygon([CGPoint(x:239,y:185),CGPoint(x:239,y:152),CGPoint(x:272,y:152)],color)
            polygon([CGPoint(x:239,y:185),CGPoint(x:239,y:152),CGPoint(x:272,y:152)],UIColor.black.withAlphaComponent(0.17))
            label(item.caption,CGRect(x:18,y:38,width:236,height:115),InkSheet.penFont(item.caption.count>62 ? 19:25),dark)
        default:
            let photo=item.kind=="Фото",leaf=item.kind=="Лист"
            fill(photo ? 0xFFFCF5:0xF9F4E9,full)
            let frame=CGRect(x:leaf ? 28:12,y:12,width:leaf ? 232:248,height:photo ? 135:145)
            if let image {
                let k=min(frame.width/image.size.width,frame.height/image.size.height)
                let w=image.size.width*k,h=image.size.height*k
                image.draw(in:CGRect(x:frame.midX-w/2,y:frame.midY-h/2,width:w,height:h))
            }
            if leaf {
                for y in stride(from:12,to:180,by:18){fill(0x666059,CGRect(x:0,y:y,width:18,height:4))}
            } else if item.kind=="Вырезка" {
                cg.setLineDash(phase:1,lengths:[7,4]);cg.setStrokeColor(dark.cgColor)
                cg.stroke(full.insetBy(dx:5,dy:5))
            } else if item.kind=="Скетч" {
                UIColor(rgb:0xD9BA7F).withAlphaComponent(0.78).setFill();cg.fill(CGRect(x:80,y:0,width:112,height:25))
            }
            label(item.caption,CGRect(x:25,y:photo ? 151:158,width:225,height:22),photo ? InkSheet.penFont(17):.systemFont(ofSize:13),dark,true)
        }
    }
}
