import UIKit

extension PagePrint {
    // All exports and the live sheet share the same coordinates. Measure before
    // drawing so a tall table stays on the page and ink can be drawn over it.
    static func typeset(_ page:PadPage, _ layout:PageLayout, below picture:CGFloat, in cg:CGContext) {
        let margin=CGFloat(min(95,max(18,layout.margin)))
        let box=page.sheetBounds
        let width=box.width-2*margin
        let top=max(margin,picture), height=box.height-margin-top
        let ink=UIColor(white:0.13,alpha:1)
        let rule=UIColor(white:0.26,alpha:0.75)
        let options:NSStringDrawingOptions=[.usesLineFragmentOrigin,.usesFontLeading]
        func line(_ x:CGFloat,_ y:CGFloat,_ dx:CGFloat,_ dy:CGFloat) {
            cg.setStrokeColor(rule.cgColor);cg.setLineWidth(0.9)
            cg.move(to:CGPoint(x:x,y:y));cg.addLine(to:CGPoint(x:x+dx,y:y+dy));cg.strokePath()
        }
        if layout.ruled {
            line(margin-10,margin/2,0,box.height-margin)
        }
        guard height>0 else{return}
        func run(_ size:CGFloat,draw:Bool)->CGFloat {
            var y:CGFloat=0
            let gap=size*0.68
            let normal=UIFont.systemFont(ofSize:size)
            let bold=UIFont.boldSystemFont(ofSize:size)
            @discardableResult
            func words(_ text:String,_ font:UIFont,_ x:CGFloat,_ top:CGFloat,_ w:CGFloat,
                       _ paint:Bool,_ crossed:Bool=false)->CGFloat {
                var attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:ink]
                if crossed {attrs[.strikethroughStyle]=NSUnderlineStyle.single.rawValue}
                let value=text as NSString
                let h=ceil(max(font.lineHeight,value.boundingRect(with:CGSize(width:w,height:1000000),options:options,attributes:attrs,context:nil).height))
                if paint {
                    value.draw(with:CGRect(x:x,y:top,width:w,height:h+1),options:options,attributes:attrs,context:nil)
                }
                return h
            }
            if !page.text.isEmpty { y += words(page.text,normal,0,y,width,draw)+gap }
            for item in layout.elements where item.valid {
                let text=item.cells[0][0]
                switch item.kind {
                case .title:
                    let title=UIFont(name:"Georgia-Bold",size:size*1.35) ?? UIFont.boldSystemFont(ofSize:size*1.35)
                    y += words(text,title,0,y,width,draw)
                case .body:y += words(text,normal,0,y,width,draw)
                case .quote:
                    let h=words(text,UIFont.italicSystemFont(ofSize:size),size,y,width-size,draw)
                    if draw {line(3,y,0,h);line(5,y,0,h)}
                    y+=h
                case .line:
                    if draw {line(0,y+gap*0.3,width,0)}
                    y += gap*0.6
                case .field:
                    let labelWidth=width*0.30
                    let a=words(text,bold,0,y,labelWidth-gap,draw)
                    let b=words(item.cells[0][1],normal,labelWidth,y,width-labelWidth,draw)
                    y+=max(a,b)+size*0.16
                    if draw {line(labelWidth,y,width-labelWidth,0)}
                case .tasks,.bullets,.numbered:
                    for (n,row) in item.cells.enumerated() {
                        let completed=item.done.contains(n)
                        if draw && item.kind == .tasks {
                            let box=CGRect(x:1,y:y+size*0.12,width:size*0.85,height:size*0.85)
                            cg.setStrokeColor(ink.cgColor);cg.setLineWidth(1.3);cg.strokeEllipse(in:box)
                            if completed {ink.setFill();cg.fillEllipse(in:box.insetBy(dx:3,dy:3))}
                        } else if item.kind != .tasks {words(item.prefix(n),normal,0,y,size*2,draw)}
                        let indent=size*(item.kind == .numbered ? 2:1.45)
                        y+=words(row[0],normal,indent,y,width-indent,draw,completed)+size*0.24
                    }
                case .table:
                    let col=width/CGFloat(item.width)
                    let inset=size*0.36
                    for (n,row) in item.cells.enumerated() {
                        let head=item.heading && n==0
                        let font=UIFont.systemFont(ofSize:size*0.86,weight:head ? .semibold:.regular)
                        var h=font.lineHeight
                        for value in row { h=max(h,words(value,font,0,0,col-2*inset,false)) }
                        h+=2*inset
                        if draw {
                            let rect=CGRect(x:0,y:y,width:width,height:h)
                            if head {UIColor(white:0.84,alpha:1).setFill();cg.fill(rect)}
                            else {UIColor(white:0.993,alpha:0.94).setFill();cg.fill(rect)}
                            for (j,cell) in row.enumerated() {
                                let x=CGFloat(j)*col
                                line(x,y,0,h)
                                words(cell,font,x+inset,y+inset,col-2*inset,true)
                            }
                            line(width,y,0,h);line(0,y,width,0);line(0,y+h,width,0)
                        }
                        y+=h
                    }
                }
                y+=gap
            }
            return max(0,y-gap)
        }
        var size:CGFloat=21
        var used=run(size,draw:false)
        while used>height && size>11 {size-=1;used=run(size,draw:false)}
        let scale=min(1,height/max(1,used))
        cg.saveGState()
        cg.translateBy(x:margin+width*(1-scale)/2,y:top)
        cg.scaleBy(x:scale,y:scale)
        _=run(size,draw:true)
        cg.restoreGState()
    }
}
