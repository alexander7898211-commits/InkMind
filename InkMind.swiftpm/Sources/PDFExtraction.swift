import Foundation
import PDFKit
import Vision
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
private typealias DocumentFont=NSFont
#else
import UIKit
private typealias DocumentFont=UIFont
#endif

// One instance per job. PDFKit objects stay on the worker, never on the shelf.
final class PDFExtraction {
    private let document:PDFDocument
    private let folder:URL
    private var outline=[Int:[(String,Int)]]()
    var total:Int {document.pageCount}
    private(set) var scans=0,images=0,omitted=0,empty=0
    private var imageBytes=0

    init(url:URL,folder:URL)throws {
        guard let file=PDFDocument(url:url),!file.isLocked,file.allowsCopying else{throw BookError.encrypted}
        guard file.pageCount>0,file.pageCount<=10000 else{throw BookError.tooLarge}
        document=file;self.folder=folder
        if let root=file.outlineRoot {inspect(root,depth:0)}
    }
    private func inspect(_ root:PDFOutline,depth:Int){
        guard depth<8 else{return}
        for n in 0..<min(3000,root.numberOfChildren){
            guard let node=root.child(at:n) else{continue}
            if let label=node.label,let page=node.destination?.page {
                let key=label.lowercased().filter{$0.isLetter || $0.isNumber}
                if !key.isEmpty {outline[document.index(for:page),default:[]].append((key,min(depth+1,2)))}
            }
            inspect(node,depth:depth+1)
        }
    }

    private func text(_ page:PDFPage,_ crop:CGRect)throws->[PrintLine] {
        let count=page.numberOfCharacters
        guard count<300000 else{throw BookError.tooLarge}
        guard count>0,let selection=page.selection(for:NSRange(location:0,length:count)) else{return []}
        var lines=[PrintLine]()
        for line in selection.selectionsByLine() {
            let frame=line.bounds(for:page)
            guard !frame.isNull,!frame.isInfinite,let attributed=line.attributedString else{continue}
            let raw=attributed.string
            let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !trimmed.isEmpty else{continue}
            let range=(raw as NSString).range(of:trimmed)
            guard range.location != NSNotFound else{continue}
            let box=CGRect(x:(frame.minX-crop.minX)/crop.width,y:(crop.maxY-frame.maxY)/crop.height,
                           width:frame.width/crop.width,height:frame.height/crop.height)
            var runs=[PrintRun](),sizes=[(NSRange,CGFloat)]()
            var size:CGFloat=0
            attributed.enumerateAttributes(in:range){attrs,r,_ in
                guard let font=attrs[.font] as? DocumentFont else{return}
                let local=NSRange(location:r.location-range.location,length:r.length)
                let traits=font.fontDescriptor.symbolicTraits
                let name=font.fontName.lowercased()
                #if os(macOS)
                let i=traits.contains(.italic),b=traits.contains(.bold)
                #else
                let i=traits.contains(.traitItalic),b=traits.contains(.traitBold)
                #endif
                let italic=i || name.contains("italic") || name.contains("oblique")
                let heavy=b || name.contains("bold")
                let raised=(attrs[.baselineOffset] as? NSNumber)?.doubleValue ?? 0
                runs.append(PrintRun(range:local,italic:italic,bold:heavy,raised:raised>0))
                sizes.append((local,font.pointSize))
                size=max(size,font.pointSize)
            }
            for n in runs.indices where sizes[n].1<size*0.83 {runs[n].raised=true}
            runs.removeAll{!$0.raised && !$0.bold && !$0.italic}
            // PDFKit may report all extracted runs as 1 pt with a text matrix.
            let em=size>2 && size<frame.height*2 ? size:max(1,frame.height*0.85)
            lines.append(PrintLine(text:trimmed,box:box,size:em,runs:runs))
        }
        return lines
    }
    private func render(_ page:PDFPage,_ crop:CGRect,limit:CGFloat)->CGImage? {
        let scale=limit/max(crop.width,crop.height)
        let w=max(1,Int(crop.width*scale)),h=max(1,Int(crop.height*scale))
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{return nil}
        ctx.setFillColor(red:1,green:1,blue:1,alpha:1)
        ctx.fill(CGRect(x:0,y:0,width:w,height:h))
        ctx.scaleBy(x:scale,y:scale)
        page.draw(with:.cropBox,to:ctx)
        return ctx.makeImage()
    }
    private func recognize(_ cg:CGImage,height:CGFloat)throws->[PrintLine] {
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection=true
        let available=try request.supportedRecognitionLanguages()
        let langs=["ru","en"].compactMap{code in available.first{$0.hasPrefix(code)}}
        if !langs.isEmpty {request.recognitionLanguages=langs}
        try VNImageRequestHandler(cgImage:cg,options:[:]).perform([request])
        return (request.results ?? []).compactMap{item in
            guard let best=item.topCandidates(1).first else{return nil}
            let text=best.string.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty else{return nil}
            var box=item.boundingBox
            box.origin.y=1-box.maxY
            return PrintLine(text:text,box:box,size:box.height*height)
        }
    }
    // Preserve substantial non-text areas such as full-page plates and figures between paragraphs.
    private func picture(_ cg:CGImage,box:CGRect)throws->PrintLine? {
        let rect=box.applying(CGAffineTransform(scaleX:CGFloat(cg.width),y:CGFloat(cg.height))).integral
        guard let part=cg.cropping(to:rect) else{return nil}
        var pixels=[UInt8](repeating:255,count:64*64)
        let visible=pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx=CGContext(data:raw.baseAddress,width:64,height:64,bitsPerComponent:8,bytesPerRow:64,
                space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else{return false}
            ctx.interpolationQuality = .medium
            ctx.draw(part,in:CGRect(x:0,y:0,width:64,height:64))
            return raw.filter{$0<226}.count>90
        }
        guard visible else{return nil}
        guard images<250,imageBytes<19*1024*1024 else{omitted+=1;return nil}
        let data=NSMutableData()
        guard let output=CGImageDestinationCreateWithData(data,UTType.jpeg.identifier as CFString,1,nil) else{return nil}
        CGImageDestinationAddImage(output,part,[kCGImageDestinationLossyCompressionQuality:0.74] as CFDictionary)
        guard CGImageDestinationFinalize(output) else{omitted+=1;return nil}
        guard imageBytes+data.length<=20*1024*1024 else{omitted+=1;return nil}
        let name="figure-\(images+1).jpg"
        try (data as Data).write(to:folder.appendingPathComponent(name))
        imageBytes+=data.length;images+=1
        return PrintLine(text:"",box:box,size:0,picture:name)
    }
    func page(_ i:Int,settings:ReflowSettings)throws->[PrintLine] {
        guard let page=document.page(at:i) else{throw BookError.invalid}
        let crop=page.bounds(for:.cropBox)
        guard crop.width>=1,crop.height>=1,crop.width<100000,crop.height<100000 else{throw BookError.invalid}
        var rows=try text(page,crop)
        let needScan=settings.ocr==1 || (settings.ocr==0 && rows.reduce(0,{$0+$1.text.count})<5)
        var bitmap:CGImage?
        if needScan {
            guard let cg=render(page,crop,limit:2050) else{throw BookError.invalid}
            bitmap=cg;scans+=1
            let scan=try recognize(cg,height:crop.height)
            if !scan.isEmpty {rows=scan}
        }
        if let entries=outline[i] {
            for j in rows.indices where rows[j].text.count<160 {
                let key=rows[j].text.lowercased().filter{$0.isLetter || $0.isNumber}
                if let entry=entries.first(where:{$0.0==key}) {rows[j].outline=entry.1}
            }
        }
        if settings.pictures {
            var bottom:CGFloat=0
            var areas=[CGRect]()
            for row in rows.sorted(by:{$0.box.minY<$1.box.minY}) {
                let gap=min(1,row.box.minY)-bottom
                if gap>0.135 {areas.append(CGRect(x:0,y:bottom+0.006,width:1,height:gap-0.012))}
                bottom=max(bottom,row.box.maxY)
            }
            if bottom<0.865 {areas.append(CGRect(x:0,y:bottom,width:1,height:1-bottom))}
            if !areas.isEmpty,let cg=bitmap ?? render(page,crop,limit:1280){
                for area in areas {
                    if let image=try picture(cg,box:area) {
                        let j=rows.firstIndex(where:{$0.box.minY>area.midY}) ?? rows.count
                        rows.insert(image,at:j)
                    }
                }
            }
        }
        if rows.isEmpty {empty+=1}
        return rows
    }
}
