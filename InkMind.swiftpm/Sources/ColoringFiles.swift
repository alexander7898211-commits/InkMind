import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct ColoringSheet: Identifiable, Codable, Hashable {
    let id:UUID
    var title:String
    let origin:URL?
    let numbered:Bool
    let palette:Int
    let created:Date

    var directory:URL { StudioDisk.folder("Colorings").appendingPathComponent(id.uuidString,isDirectory:true) }
    var outline:URL { directory.appendingPathComponent("outline.png") }
    var paint:URL { directory.appendingPathComponent("paint.png") }
    var preview:URL { directory.appendingPathComponent("preview.png") }
    var numbers:URL { directory.appendingPathComponent("scheme.json") }
    var metadata:URL { directory.appendingPathComponent("sheet.json") }
    var modified:Date { (try? paint.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? created }
}

enum ColoringError: LocalizedError {
    case file, limit, page, network, blocked, drawing
    var errorDescription:String? {
        switch self {
        case .file: return "Не удалось открыть этот лист. Выберите PDF без пароля или изображение."
        case .limit: return "Слишком большой файл. Выберите лист размером до 32 МБ."
        case .page: return "В файле нет такой страницы."
        case .network: return "Не удалось получить лист с сайта. Проверьте подключение и повторите попытку."
        case .blocked: return "Сайт не отдал PDF раскраски. Выберите другой лист."
        case .drawing: return "Не удалось прочитать сохранённую работу. Оригинал остался на iPad."
        }
    }
}

private final class ColoringRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

enum ColoringFiles {
    static let maxBytes = 32_000_000
    private static let session:URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 90
        return URLSession(configuration:config)
    }()

    @MainActor static func download(_ url:URL) async throws -> Data {
        guard ColoringCatalog.validSheet(url) else { throw ColoringError.blocked }
        return try await receive(url)
    }

    private static func receive(_ url:URL) async throws -> Data {
        var request = URLRequest(url:url,timeoutInterval:25)
        request.setValue("application/pdf",forHTTPHeaderField:"Accept")
        let (bytes,response) = try await session.bytes(for:request,delegate:ColoringRedirect())
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == url else { throw ColoringError.network }
        guard http.expectedContentLength <= Int64(maxBytes) else { throw ColoringError.limit }
        var result = Data()
        if response.expectedContentLength > 0 { result.reserveCapacity(Int(response.expectedContentLength)) }
        for try await byte in bytes {
            guard result.count < maxBytes else { throw ColoringError.limit }
            if result.count % 16384 == 0 { try Task.checkCancellation() }
            result.append(byte)
        }
        guard result.starts(with:"%PDF-".utf8) else { throw ColoringError.blocked }
        return result
    }

    static func local(_ url:URL) throws -> (Data,Int) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if let n = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize, n > maxBytes { throw ColoringError.limit }
        let data = try Data(contentsOf:url)
        guard data.count <= maxBytes else { throw ColoringError.limit }
        if data.starts(with:"%PDF-".utf8) {
            guard let source = CGDataProvider(data:data as CFData), let doc = CGPDFDocument(source),
                  doc.isUnlocked,doc.numberOfPages > 0 else { throw ColoringError.file }
            return (data,doc.numberOfPages)
        }
        guard CGImageSourceCreateWithData(data as CFData,nil) != nil else { throw ColoringError.file }
        return (data,1)
    }

    // Fix the working resolution once. Reopening a saved sheet always uses the
    // exact same pixels even after device rotation or a PDF renderer update.
    static func create(sheet:ColoringSheet,data:Data,page:Int) throws {
        guard data.count <= maxBytes else { throw ColoringError.limit }
        let bitmap:CGImage
        if data.starts(with:"%PDF-".utf8) {
            guard let source = CGDataProvider(data:data as CFData), let doc = CGPDFDocument(source),
                  doc.isUnlocked, page > 0, page <= doc.numberOfPages, let pdf = doc.page(at:page)
            else { throw ColoringError.page }
            let rect = pdf.getBoxRect(.cropBox).standardized
            let turn = pdf.rotationAngle % 180 != 0
            let w = turn ? rect.height : rect.width, h = turn ? rect.width : rect.height
            let canvas = try grayCanvas(w,h)
            let bounds = CGRect(x:0,y:0,width:canvas.width,height:canvas.height)
            canvas.concatenate(pdf.getDrawingTransform(.cropBox,rect:bounds,rotate:0,preserveAspectRatio:true))
            canvas.drawPDFPage(pdf)
            guard let picture = canvas.makeImage() else { throw ColoringError.file }
            bitmap = picture
        } else {
            let options:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:2500]
            guard let source = CGImageSourceCreateWithData(data as CFData,nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
            else { throw ColoringError.file }
            let canvas = try grayCanvas(CGFloat(image.width),CGFloat(image.height))
            canvas.interpolationQuality = .high
            canvas.draw(image,in:CGRect(x:0,y:0,width:canvas.width,height:canvas.height))
            guard let picture = canvas.makeImage() else { throw ColoringError.file }
            bitmap = picture
        }
        try persist(sheet,bitmap:bitmap)
    }

    static func example(_ sheet:ColoringSheet) throws {
        let w = ColoringButterfly.width, h = ColoringButterfly.height
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                  space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)
        else { throw ColoringError.drawing }
        ColoringButterfly.draw(ctx,outline:true)
        guard let image = ctx.makeImage() else { throw ColoringError.drawing }
        try persist(sheet,bitmap:image)
    }

    private static func persist(_ sheet:ColoringSheet,bitmap:CGImage) throws {
        try Task.checkCancellation()
        guard !FileManager.default.fileExists(atPath:sheet.directory.path) else { throw CocoaError(.fileWriteFileExists) }
        do {
            try StudioDisk.write(try png(bitmap),to:sheet.outline)
            try StudioDisk.write(try preview(outline:bitmap,paint:nil),to:sheet.preview)
            try Task.checkCancellation()
            try StudioDisk.save(sheet,to:sheet.metadata)
        } catch {
            try? FileManager.default.removeItem(at:sheet.directory)
            throw error
        }
    }

    private static func grayCanvas(_ w:CGFloat,_ h:CGFloat) throws -> CGContext {
        guard w.isFinite,h.isFinite,w >= 1,h >= 1,w < 200_000,h < 200_000 else { throw ColoringError.file }
        let scale = min(2500/max(w,h),sqrt(4_300_000/(w*h)))
        let width = Int(w*scale),height = Int(h*scale)
        guard min(width,height) >= 96,
              let canvas = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width,
                                     space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)
        else { throw ColoringError.file }
        canvas.setFillColor(gray:1,alpha:1)
        canvas.fill(CGRect(x:0,y:0,width:width,height:height))
        return canvas
    }

    private static let rgb = CGColorSpace(name:CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue

    static func image(_ pixels:[UInt32],width:Int,height:Int) throws -> CGImage {
        guard width > 0,height > 0,pixels.count == width*height,
              let provider = pixels.withUnsafeBytes({ CGDataProvider(data:Data($0) as CFData) }),
              let image = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,
                                  space:rgb,bitmapInfo:CGBitmapInfo(rawValue:info),provider:provider,
                                  decode:nil,shouldInterpolate:true,intent:.defaultIntent)
        else { throw ColoringError.drawing }
        return image
    }

    static func png(_ image:CGImage) throws -> Data {
        let output = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(output,UTType.png.identifier as CFString,1,nil) else {
            throw ColoringError.drawing
        }
        CGImageDestinationAddImage(dest,image,nil)
        guard CGImageDestinationFinalize(dest) else { throw ColoringError.drawing }
        return output as Data
    }

    private static func preview(outline:CGImage,paint:CGImage?) throws -> Data {
        let w = max(1,outline.width*520/max(outline.width,outline.height))
        let h = max(1,outline.height*520/max(outline.width,outline.height))
        let bounds = CGRect(x:0,y:0,width:w,height:h)
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                  space:rgb,bitmapInfo:info) else { throw ColoringError.drawing }
        ctx.interpolationQuality = .high
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(bounds)
        if let paint { ctx.draw(paint,in:bounds) }
        ctx.setBlendMode(.multiply)
        ctx.draw(outline,in:bounds)
        guard let image = ctx.makeImage() else { throw ColoringError.drawing }
        return try png(image)
    }

    private static func bitmap(_ url:URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              (1...2500).contains(w), (1...2500).contains(h), w*h <= 4_500_000,
              let picture = CGImageSourceCreateImageAtIndex(source,0,nil) else { throw ColoringError.drawing }
        return picture
    }

    static func open(_ item:ColoringSheet) throws -> ColoringRaster {
        let source = try bitmap(item.outline)
        let w = source.width,h = source.height
        let box = CGRect(x:0,y:0,width:w,height:h)
        var gray = [UInt8](repeating:255,count:w*h)
        try gray.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data:raw.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                      space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)
            else { throw ColoringError.drawing }
            ctx.draw(source,in:box)
        }
        var painted:[UInt32]?
        if FileManager.default.fileExists(atPath:item.paint.path) {
            let previous = try bitmap(item.paint)
            guard previous.width == w,previous.height == h else { throw ColoringError.drawing }
            var pixels = [UInt32](repeating:0xFFFFFFFF,count:w*h)
            try pixels.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data:raw.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                          space:rgb,bitmapInfo:info) else { throw ColoringError.drawing }
                ctx.draw(previous,in:box)
            }
            for i in pixels.indices { pixels[i] |= 0xFF000000 }
            painted = pixels
        }
        try Task.checkCancellation()
        let raster = try ColoringRaster(width:w,height:h,gray:gray,paint:painted)
        if item.numbered {
            let previous = try? StudioDisk.load([ColoringRaster.NumberRegion].self,from:item.numbers)
            if let previous, raster.restoreNumberRegions(previous) { return raster }
            if item.palette == -1 { try ColoringButterfly.apply(to:raster) }
            let regions = raster.numberRegions
            try? StudioDisk.save(regions,to:item.numbers)
        }
        return raster
    }

    static func list() throws -> [ColoringSheet] {
        let root = StudioDisk.folder("Colorings")
        let fm = FileManager.default
        guard fm.fileExists(atPath:root.path) else { return [] }
        let urls = try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
        return urls.compactMap { url -> (ColoringSheet,Date)? in
            guard UUID(uuidString:url.lastPathComponent) != nil,
                  let item = try? StudioDisk.load(ColoringSheet.self,from:url.appendingPathComponent("sheet.json")),
                  item.id.uuidString == url.lastPathComponent else { return nil }
            return (item,item.modified)
        }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    static func store(_ item:ColoringSheet,paint:[UInt32],width:Int,height:Int) throws {
        let outline = try bitmap(item.outline)
        guard width == outline.width,height == outline.height else { throw ColoringError.drawing }
        let bitmap = try image(paint,width:width,height:height)
        try StudioDisk.write(try png(bitmap),to:item.paint)
        try StudioDisk.write(try preview(outline:outline,paint:bitmap),to:item.preview)
    }
}
