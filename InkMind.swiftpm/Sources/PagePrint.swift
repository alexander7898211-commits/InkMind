import SwiftUI
import PencilKit

enum PagePrint {
    static let box = CGRect(x:0,y:0,width:704,height:960)
    static func paper(_ style:LeafStyle)->UIImage {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(bounds:box,format:fmt).image { g in
            UIColor(red:0.991,green:0.982,blue:0.945,alpha:1).setFill(); g.fill(box)
            let c = g.cgContext
            let graphite = UIColor(red:0.23,green:0.26,blue:0.27,alpha:0.24)
            c.setStrokeColor(graphite.cgColor); c.setFillColor(graphite.cgColor); c.setLineWidth(0.7)
            func line(_ x:CGFloat,_ y:CGFloat,_ a:CGFloat,_ b:CGFloat) {
                c.move(to:CGPoint(x:x,y:y)); c.addLine(to:CGPoint(x:a,y:b)); c.strokePath()
            }
            func label(_ name:String,_ x:CGFloat,_ y:CGFloat){
                (name as NSString).draw(at:CGPoint(x:x,y:y),withAttributes:[.font:UIFont.systemFont(ofSize:14,weight:.medium),.foregroundColor:UIColor.darkGray])
            }
            switch style {
            case .plain: break
            case .cornell,.lined,.square,.dots:
                let step = style == .square || style == .dots ? 24 : 32
                for y in stride(from:48,through:928,by:step) {
                    if style == .dots {
                        for x in stride(from:28,through:676,by:step) { c.fillEllipse(in:CGRect(x:x,y:y,width:2,height:2)) }
                    } else { line(28,CGFloat(y),676,CGFloat(y)) }
                }
                if style == .square { for x in stride(from:28,through:676,by:step){ line(CGFloat(x),48,CGFloat(x),912) } }
                if style == .cornell { line(195,48,195,784); line(28,784,676,784)
                    label("Ключевые слова",30,22); label("Записи",202,22); label("Итог",30,790) }
            case .week,.meeting:
                let titles = style == .week ? ["ПН","ВТ","СР","ЧТ","ПТ","СБ","ВС"] : ["Тема и участники","Обсудить","Решения","Кто и к какому сроку"]
                for (i,title) in titles.enumerated() {
                    let top = CGFloat(24+900*i/titles.count)
                    line(28,top,676,top); label(title,30,top+6)
                }
            case .planner:
                for i in 0..<16 { let y = CGFloat(50+i*55); label("\(i+7) ч",30,y); line(78,y+18,676,y+18) }
            case .music:
                for i in 0...8 { for n in 0...4 { let y=CGFloat(50+i*100+10*n); line(28,y,676,y) } }
            }
        }
    }
    static func ink(_ value:Data)->UIImage? {
        guard let drawing = try? PKDrawing(data:value),!drawing.strokes.isEmpty else {return nil}
        var image:UIImage?
        UITraitCollection(userInterfaceStyle:.light).performAsCurrent { image = drawing.image(from:box,scale:2) }
        return image
    }
    static func image(_ page:PadPage, onlyContent:Bool=false)->UIImage {
        let fmt=UIGraphicsImageRendererFormat(); fmt.scale=2
        return UIGraphicsImageRenderer(bounds:box,format:fmt).image { g in
            if onlyContent {UIColor.white.setFill();g.fill(box)}
            else {paper(page.style).draw(in:box)}
            if page.showPicture,let data = page.picture,let image=UIImage(data:data) {
                let ratio=min(624/max(1,image.size.width),440/max(1,image.size.height))
                let size=CGSize(width:image.size.width*ratio,height:image.size.height*ratio)
                image.draw(in:CGRect(x:352-size.width/2,y:256-size.height/2,width:size.width,height:size.height))
            }
            if !onlyContent && page.showText {
                let y:CGFloat = page.showPicture && page.picture != nil ? 490:36
                let region=CGRect(x:36,y:y,width:632,height:924-y)
                var font=UIFont.systemFont(ofSize:21)
                while font.pointSize>9 && (page.text as NSString).boundingRect(with:CGSize(width:632,height:99999),options:.usesLineFragmentOrigin,attributes:[.font:font],context:nil).height > region.height {
                    font=font.withSize(font.pointSize-1)
                }
                (page.text as NSString).draw(in:region,withAttributes:[.font:font,.foregroundColor:UIColor(white:0.14,alpha:1)])
            }
            for layer in page.layers where layer.visible {ink(layer.ink)?.draw(in:box)}
        }
    }
    static func escaped(_ text:String)->String {
        text.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
    }
    static func export(_ pad:PadFile,_ index:Int,_ ext:String) throws ->URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true).appendingPathComponent("InkMind."+ext)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        switch ext {
        case "pdf":
            try UIGraphicsPDFRenderer(bounds:box).writePDF(to:url){ctx in
                for page in pad.pages {autoreleasepool {ctx.beginPage();image(page).draw(in:box)}}
            }
        case "svg":
            var base=pad.pages[index]
            let layers=base.layers
            base.layers=[]
            let img=image(base).pngData()?.base64EncodedString() ?? ""
            var xml="<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"704\" height=\"960\" viewBox=\"0 0 704 960\"><image width=\"704\" height=\"960\" href=\"data:image/png;base64,\(img)\"/>"
            for layer in layers where layer.visible {
                guard let strokes=try? PKDrawing(data:layer.ink).strokes else {continue}
                for s in strokes {
                    let points=s.path.map { $0.location.applying(s.transform) }.map { "\(Int($0.x)),\(Int($0.y))" }.joined(separator:" ")
                    var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
                    s.ink.color.resolvedColor(with:UITraitCollection(userInterfaceStyle:.light)).getRed(&r,green:&g,blue:&b,alpha:&a)
                    let color="rgb(\(Int(r*255)),\(Int(g*255)),\(Int(b*255)))"
                    let w=s.path.first?.size.width ?? 2
                    xml += "<polyline points=\"\(points)\" fill=\"none\" stroke=\"\(color)\" opacity=\"\(a)\" stroke-linecap=\"round\" stroke-linejoin=\"round\" stroke-width=\"\(w)\"/>"
                }
            }
            try StudioDisk.write(Data((xml+"</svg>").utf8),to:url)
        case "html":
            let html = """
            <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>body{margin:6vh auto;background:#faf6ea;color:#2e2820;padding:16px;max-width:680px;font:21px/1.6 Georgia}article{white-space:pre-wrap}img{width:100%}@media print{button{display:none}}</style>
            <button onclick="window.print()">Печать / PDF</button><button onclick="let a=document.createElement('a');a.href=URL.createObjectURL(new Blob([document.querySelector('article').innerText],{type:'text/plain'}));a.download='InkMind.txt';a.click()">Скачать текст</button>
            <h1>\(escaped(pad.title))</h1><article contenteditable="plaintext-only">\(escaped(pad.bodyText))</article>
            """
            try StudioDisk.write(Data(html.utf8),to:url)
        default:
            guard let data=image(pad.pages[index]).pngData() else {throw CocoaError(.fileWriteUnknown)}
            try StudioDisk.write(data,to:url)
        }
        return url
    }
}

struct ExportSheet:Identifiable {
    let id = UUID()
    let item:Any
}
struct SystemShare:UIViewControllerRepresentable {
    let item:Any
    func makeUIViewController(context:Context)->UIActivityViewController {
        UIActivityViewController(activityItems:[item],applicationActivities:nil)
    }
    func updateUIViewController(_ controller:UIActivityViewController,context:Context){}
}
