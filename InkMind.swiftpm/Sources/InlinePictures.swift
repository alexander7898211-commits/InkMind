import UIKit
import ImageIO

// Layout reads JPEG headers only. Only visible pages request decoded images.
enum InlinePictures {
    static let key = NSAttributedString.Key("InkMindPicture")
    static let inset: CGFloat = 9
    private static let dimensions: NSCache<NSURL,NSValue> = {
        let cache = NSCache<NSURL,NSValue>()
        cache.countLimit = 500
        return cache
    }()

    static func size(at url: URL) -> CGSize? {
        if let hit = dimensions.object(forKey:url as NSURL) { return hit.cgSizeValue }
        guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let h = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              w.intValue > 0, h.intValue > 0 else { return nil }
        let size = CGSize(width:w.doubleValue,height:h.doubleValue)
        dimensions.setObject(NSValue(cgSize:size),forKey:url as NSURL)
        return size
    }

    static func layout(_ text: NSAttributedString, book: Book, pictures: Set<Int>, page: CGSize) -> NSAttributedString {
        let lines = PictureLine.find(in:text.string,available:pictures)
        guard !lines.isEmpty else { return text }
        let rendered = NSMutableAttributedString(attributedString:text)
        for line in lines {
            guard let natural = size(at:book.illustration(line.number)),
                  let fitted = PictureLine.fit(natural,page:page) else { continue }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byClipping
            paragraph.alignment = .center
            paragraph.minimumLineHeight = fitted.height + inset * 2
            paragraph.maximumLineHeight = paragraph.minimumLineHeight
            let whole = (text.string as NSString).lineRange(for:line.range)
            rendered.setAttributes([.font:UIFont.systemFont(ofSize:1), .foregroundColor:UIColor.clear,
                                    .paragraphStyle:paragraph, .kern:0],range:whole)
            rendered.addAttribute(key,value:line.number,range:line.range)
        }
        return rendered
    }

    static func frame(for glyph: Int, in layout: NSLayoutManager, size: CGSize, width: CGFloat) -> CGRect {
        let line = layout.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil)
        let available = CGRect(x:4,y:line.minY + 4 + inset,
                               width:max(1,width - 8),height:max(1,line.height - 2*inset))
        let scale = min(available.width / size.width,available.height / size.height)
        let w = floor(size.width * scale), h = floor(size.height * scale)
        return CGRect(x:floor(available.midX-w/2),y:floor(available.midY-h/2),width:max(1,w),height:max(1,h))
    }

    private static let cache: NSCache<NSString,UIImage> = {
        let images = NSCache<NSString,UIImage>()
        images.countLimit = 14
        images.totalCostLimit = 20 * 1024 * 1024
        return images
    }()

    static func image(file: URL, pixels: Int, gray: Bool) async -> UIImage? {
        let key = "\(file.path)@\(pixels)-\(gray)" as NSString
        if let hit = cache.object(forKey:key) { return hit }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                       kCGImageSourceCreateThumbnailWithTransform:true,
                       kCGImageSourceShouldCacheImmediately:true,
                       kCGImageSourceThumbnailMaxPixelSize:pixels] as CFDictionary
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(file as CFURL,nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source,0,options),
              !Task.isCancelled else { return nil }
        var image = UIImage(cgImage:cg)
        if gray, let context = CGContext(data:nil,width:cg.width,height:cg.height,bitsPerComponent:8,
                                         bytesPerRow:0,space:CGColorSpaceCreateDeviceGray(),
                                         bitmapInfo:CGImageAlphaInfo.none.rawValue) {
            context.draw(cg,in:CGRect(x:0,y:0,width:CGFloat(cg.width),height:CGFloat(cg.height)))
            if let raster = context.makeImage() { image = UIImage(cgImage:raster) }
        }
        cache.setObject(image,forKey:key,cost:cg.bytesPerRow * cg.height)
        return image
    }
}

final class PictureView: UIImageView {
    let title: String
    let offset: Int
    private var request: Task<Void,Never>?

    init(file: URL, frame: CGRect, number: Int, offset: Int, scale: CGFloat) {
        title = "Иллюстрация \(number)"
        self.offset = offset
        super.init(frame:frame)
        contentMode = .scaleAspectFit
        isUserInteractionEnabled = false
        let pixels = min(1600,max(96,Int(ceil(max(frame.width,frame.height)*scale))))
        let gray = InkMode.active
        request = Task { [weak self] in
            let preview = await InlinePictures.image(file:file,pixels:pixels,gray:gray)
            guard !Task.isCancelled, let self else { return }
            self.image = preview ?? UIImage(systemName:"photo")
            self.tintColor = .secondaryLabel
        }
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { request?.cancel() }
}
