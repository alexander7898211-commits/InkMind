import UIKit

// Only touches that start on artwork are intercepted. The same transform is
// used for preview and commit, with one undo record per complete gesture.
final class StickerTouch:UIView {
    weak var marks:Marginalia?
    var tapped:((Annotation)->Void)?
    var commit:((Annotation,CGPoint)->Void)?
    private var fingers=[UITouch]()
    private var mark:Annotation?
    private var origin=CGPoint.zero
    private var stickerCenter=CGPoint.zero
    private var distance:CGFloat=1
    private var heading:CGFloat=0
    private var grabbed=false
    private var hold:Task<Void,Never>?

    override func point(inside point:CGPoint,with event:UIEvent?)->Bool {
        !fingers.isEmpty || marks?.sticker(at:point) != nil
    }
    private func geometry()->(CGPoint,CGFloat,CGFloat) {
        let a=fingers[0].location(in:self)
        guard fingers.count>1 else{return(a,1,0)}
        let b=fingers[1].location(in:self)
        return (CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2),max(1,hypot(b.x-a.x,b.y-a.y)),atan2(b.y-a.y,b.x-a.x))
    }
    private func drawPreview(){
        guard let mark else{return}
        marks?.preview=(mark.id,stickerCenter,mark.stickerScale ?? 1,mark.stickerAngle ?? 0)
    }
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) {
        guard let touch=touches.first else{return}
        if fingers.isEmpty {
            guard let (item,p)=marks?.sticker(at:touch.location(in:self)) else{return}
            mark=item;stickerCenter=p
            hold=Task { @MainActor [weak self] in
                try? await Task.sleep(for:.milliseconds(235))
                if !Task.isCancelled { self?.grabbed=true; self?.drawPreview() }
            }
        }
        fingers.append(contentsOf:touches)
        (origin,distance,heading)=geometry()
        if fingers.count>1 {grabbed=true;drawPreview()}
    }
    override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent?) {
        guard var item=mark,!fingers.isEmpty else{return}
        let (p,d,a)=geometry()
        if !grabbed && hypot(p.x-origin.x,p.y-origin.y)<5 {return}
        grabbed=true
        if fingers.count>1 {
            let old=item.stickerScale ?? 1
            let next:Double=min(4,max(0.25,old*Double(d/distance)))
            let delta=a-heading
            let offset=CGPoint(x:stickerCenter.x-origin.x,y:stickerCenter.y-origin.y)
                .applying(CGAffineTransform(rotationAngle:delta).scaledBy(x:next/old,y:next/old))
            stickerCenter=CGPoint(x:p.x+offset.x,y:p.y+offset.y)
            item.stickerScale=next
            item.stickerAngle=((item.stickerAngle ?? 0)+delta).truncatingRemainder(dividingBy:2 * .pi)
        } else {
            stickerCenter.x += p.x-origin.x;stickerCenter.y += p.y-origin.y
        }
        stickerCenter.x=min(bounds.width-10,max(10,stickerCenter.x))
        stickerCenter.y=min(bounds.height-10,max(10,stickerCenter.y))
        mark=item
        (origin,distance,heading)=(p,d,a)
        drawPreview()
    }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) {
        fingers.removeAll { touches.contains($0) }
        guard fingers.isEmpty else{(origin,distance,heading)=geometry();return}
        if var item=mark {
            if grabbed {
                item.stickerScale=item.stickerScale ?? 1
                commit?(item,stickerCenter)
            } else { tapped?(item) }
        }
        reset()
    }
    func reset(){
        hold?.cancel();hold=nil;grabbed=false;mark=nil;fingers.removeAll();marks?.preview=nil
    }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?){reset()}
}
