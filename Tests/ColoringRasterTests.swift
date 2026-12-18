import Foundation
import CoreGraphics

// Standalone, no iOS frameworks or network access required.
@main
struct ColoringRasterTests {
    static let white = UInt32.max
    static let black:UInt32 = 0xff00_0000
    static let red:UInt32 = 0xff00_00ff
    static let blue:UInt32 = 0xffff_0000

    static func main() throws {
        try boundaries()
        try strokes()
        try numbers()
        try colorGuides()
        try history()
        try practiceSheet()
        try benchmark()
        print("Coloring raster tests passed: regions, line art, brush, undo, labels, cache and export")
    }

    static func colorGuides() throws {
        let w = 180, h = 160
        var gray = [UInt8](repeating:255,count:w*h)
        var reference = [UInt32](repeating:0xffe6_e8eb,count:w*h)
        for top in [21,105] {
            for left in [30,118] {
                for y in top...top+33 {
                    for x in left...left+31 {
                        let border = y == top || y == top+33 || x == left || x == left+31
                        let index = y*w+x
                        if border { gray[index] = 0 }
                        reference[index] = border ? black : (left == 30 ? red : blue)
                    }
                }
            }
        }
        let page = try ColoringRaster(width:w,height:h,gray:gray)
        let initial = page.numberRegions
        precondition(initial.count == 5)
        let background = page.numberRegion(x:1,y:1)!
        let upperLeft = page.numberRegion(x:45,y:40)!
        let upperRight = page.numberRegion(x:135,y:40)!
        let lowerLeft = page.numberRegion(x:45,y:120)!
        precondition(background.number(paletteCount:12) == 1)
        precondition(upperLeft.number(paletteCount:12) == upperRight.number(paletteCount:12))
        precondition(upperLeft.number(paletteCount:12) != lowerLeft.number(paletteCount:12))
        precondition(upperLeft.number(paletteCount:1) == 1)
        // Misleading center pixels must not determine a region's color.
        reference[upperLeft.y*w+upperLeft.x] = blue
        reference[upperRight.y*w+upperRight.x] = red
        let palette:[UInt32] = [blue,0xffe0_e0e0,red,black]
        precondition(!page.assignNumbers(from:[],palette:palette))
        precondition(!page.assignNumbers(from:reference,palette:[]))
        precondition(!page.assignNumbers(from:reference,palette:[0]))
        precondition(page.assignNumbers(from:reference,palette:palette))
        let mapped = page.numberRegions
        precondition(page.isEmpty && !page.canUndo)
        precondition(page.numberRegion(x:1,y:1)?.number(paletteCount:4) == 2)
        precondition(page.numberRegion(x:45,y:40)?.number(paletteCount:4) == 3)
        precondition(page.numberRegion(x:135,y:40)?.number(paletteCount:4) == 1)
        reference[0] = 0
        precondition(!page.assignNumbers(from:reference,palette:palette) && page.numberRegions == mapped)
        let saved = try JSONEncoder().encode(mapped)
        let cached = try JSONDecoder().decode([ColoringRaster.NumberRegion].self,from:saved)
        let reopened = try ColoringRaster(width:w,height:h,gray:gray)
        var invalid = cached
        invalid[0].referenceNumber = 0
        precondition(!reopened.restoreNumberRegions(invalid))
        precondition(reopened.restoreNumberRegions(cached) && reopened.numberRegions == mapped)
        precondition(!reopened.fill(x:45,y:40,color:blue,number:1,paletteCount:4))
        precondition(reopened.fill(x:45,y:40,color:red,number:3,paletteCount:4))
    }

    static func boundaries() throws {
        for size in [(0,1),(-1,1),(Int.max,2),(3000,3000),(1,8193)] {
            precondition((try? ColoringRaster(width:size.0,height:size.1,gray:[])) == nil)
        }
        precondition((try? ColoringRaster(width:2,height:2,gray:[255])) == nil)
        precondition((try? ColoringRaster(width:1,height:1,gray:[255],paint:[])) == nil)
        let tiny = try ColoringRaster(width:1,height:1,gray:[255])
        precondition(tiny.numberRegions.isEmpty && tiny.fill(x:0,y:0,color:red))
        precondition(tiny.rendered() == [red] && tiny.coloredFraction == 1)
        precondition(!tiny.fill(x:Int.max,y:Int.min,color:blue))
        precondition(!tiny.beginStroke(x:.nan,y:0,color:red,radius:20))
        precondition(!tiny.beginStroke(x:0,y:0,color:red,radius:.infinity))
        precondition(tiny.rendered(in:.null).isEmpty)

        // A two-pixel interruption in the vertical outline must not let
        // paint run across the gutter. Gray fringe gets colored underneath.
        let w = 17, h = 15
        var gray = [UInt8](repeating:255,count:w*h)
        for y in 0..<h where y != 5 && y != 6 {
            gray[y*w+7] = 128
            gray[y*w+8] = 0
        }
        let page = try ColoringRaster(width:w,height:h,gray:gray)
        precondition(page.takeDirtyRect() == CGRect(x:0,y:0,width:w,height:h))
        precondition(page.takeDirtyRect() == nil && !page.fill(x:8,y:4,color:red))
        precondition(page.fill(x:1,y:7,color:red) && !page.fill(x:5,y:1,color:red))
        precondition(page.paint[3*w+12] == white)
        precondition(page.fill(x:15,y:7,color:blue))
        let pixels = page.rendered()
        precondition(pixels[3*w+7] == 0xff00_0080 && pixels[3*w+8] == black)
        precondition(pixels[3*w+6] == red && pixels[3*w+9] == blue)
        let rect = CGRect(x:6,y:3,width:4,height:1)
        precondition(page.rendered(in:rect) == [red,0xff00_0080,black,blue])
        var target = [UInt32](repeating:0,count:w*h)
        target.withUnsafeMutableBufferPointer { page.copyRendered(into:$0,in:rect) }
        precondition(target[3*w+6] == red && target[3*w+9] == blue && target[3*w+10] == 0)
        precondition(page.rendered(in:CGRect(x:-4,y:-4,width:7,height:7)).count == 9)
        let restored = try ColoringRaster(width:w,height:h,gray:page.gray,paint:page.paint)
        precondition(restored.rendered() == pixels && !restored.isEmpty && !restored.canUndo)
        precondition(restored.clear() && restored.isEmpty && restored.undo() && restored.rendered() == pixels)
        let diagonal = try ColoringRaster(width:3,height:3,gray:[0,255,255,255,0,255,255,255,0])
        precondition(diagonal.fill(x:2,y:0,color:red) && diagonal.paint[6] == white)
    }

    static func strokes() throws {
        let w = 64, h = 48
        var gray = [UInt8](repeating:255,count:w*h)
        for y in 0..<h { gray[y*w+32] = 0 }
        let page = try ColoringRaster(width:w,height:h,gray:gray)
        _ = page.takeDirtyRect()
        precondition(!page.beginStroke(x:32,y:3,color:blue,radius:8))
        precondition(page.beginStroke(x:3.5,y:10.5,color:red,radius:4,opacity:0.5))
        let first = page.paint[10*w+3]
        precondition(first == 0xff7f_7fff)
        page.continueStroke(x:3.5,y:10.5)
        precondition(page.paint[10*w+3] == first)
        precondition(page.continueStroke(x:60.5,y:10.5) && page.endStroke())
        precondition(page.paint[10*w+31] == first && page.paint[10*w+40] == white)
        precondition(page.takeDirtyRect()!.height < CGFloat(h))
        precondition(page.undo() && page.isEmpty && page.canRedo)
        precondition(page.redo() && page.paint[10*w+31] == first)
        let previous = page.paint
        precondition(page.beginStroke(x:5.5,y:10.5,color:blue,radius:6,clipped:false))
        page.continueStroke(x:50.5,y:10.5)
        precondition(page.paint[10*w+40] == blue && page.rendered()[10*w+32] == black)
        precondition(page.cancelStroke() && page.paint == previous && !page.canRedo)
        precondition(page.beginStroke(x:10.5,y:10.5,color:white,radius:4) && page.endStroke())
        precondition(page.paint[10*w+10] == white && page.paint[10*w+20] == first)
        precondition(page.undo() && page.paint == previous)
        precondition(page.beginStroke(x:10.5,y:31.5,color:blue,radius:8,pressure:0.15))
        page.continueStroke(x:25.5,y:31.5,pressure:1)
        precondition(page.endStroke() && !page.canRedo)
        precondition(page.paint[37*w+10] == white && page.paint[37*w+25] != white)
        precondition(page.undo() && page.undo() && page.isEmpty)
    }

    static func numbers() throws {
        let w = 68, h = 47
        var gray = [UInt8](repeating:255,count:w*h)
        for y in 0..<h {
            gray[y*w+30] = 0
            gray[y*w+61] = 0
        }
        // Concave left cell with a notch through its geometric center.
        for y in 19...28 { for x in 0...23 { gray[y*w+x] = 0 } }
        let page = try ColoringRaster(width:w,height:h,gray:gray)
        let labels = page.numberRegions
        precondition(labels.count == 2 && page.numberRegion(x:64,y:5) == nil)
        precondition(page.numberRegion(x:30,y:0) == nil && page.numberRegion(x:-1,y:0) == nil)
        for label in labels {
            precondition(label.radius >= 4 && label.area >= 60 && label.number(paletteCount:0) == 0)
            for y in (label.y-label.radius)...(label.y+label.radius) {
                for x in (label.x-label.radius)...(label.x+label.radius) {
                    precondition(page.numberRegion(x:x,y:y) == label)
                }
            }
            let n = label.number(paletteCount:8)
            precondition((1...8).contains(n))
            precondition(!page.fill(x:label.x,y:label.y,color:blue,number:n%8+1,paletteCount:8))
            precondition(!page.isColored(label))
            precondition(page.fill(x:label.x,y:label.y,color:blue,number:n,paletteCount:8))
            precondition(page.isColored(label) && page.undo() && !page.isColored(label))
        }
        let saved = try JSONEncoder().encode(labels)
        let cached = try JSONDecoder().decode([ColoringRaster.NumberRegion].self,from:saved)
        let reopened = try ColoringRaster(width:w,height:h,gray:gray)
        precondition(!reopened.restoreNumberRegions([labels[0],labels[0]]))
        let corrupt = ColoringRaster.NumberRegion(id:1,x:Int.max,y:4,radius:Int.max,area:100)
        precondition(!reopened.restoreNumberRegions([corrupt]) && !reopened.isColored(corrupt))
        precondition(reopened.restoreNumberRegions(cached) && reopened.numberRegions == labels)
        let recomputed = try ColoringRaster(width:w,height:h,gray:gray)
        precondition(recomputed.numberRegions == labels)
    }

    static func history() throws {
        let w = 91, h = 19
        let noisy = (0..<(w*h)).map { UInt32($0 &* 32441) | 0xff00_0000 }
        let page = try ColoringRaster(width:w,height:h,gray:Array(repeating:255,count:w*h),paint:noisy)
        precondition(page.clear() && page.undo() && page.paint == noisy)
        precondition(page.redo() && page.isEmpty)
        for n in 0..<110 { precondition(page.fill(x:4,y:0,color:n%2 == 0 ? red : blue)) }
        var count = 0
        while page.undo() { count += 1 }
        precondition(count == 96)
        while page.redo() { count -= 1 }
        precondition(count == 0 && page.paint[0] == blue)
    }

    static func practiceSheet() throws {
        let w = ColoringButterfly.width, h = ColoringButterfly.height
        var outline = [UInt8](repeating:255,count:w*h)
        outline.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data:raw.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
            ColoringButterfly.draw(ctx,outline:true)
        }
        let start = ProcessInfo.processInfo.systemUptime
        let image = try ColoringRaster(width:w,height:h,gray:outline)
        try ColoringButterfly.apply(to:image)
        let millis = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
        let cells = image.numberRegions
        precondition(Set(cells.map { $0.number(paletteCount:7) }) == Set(1...7))
        for cell in cells {
            for y in (cell.y-cell.radius)...(cell.y+cell.radius) {
                for x in (cell.x-cell.radius)...(cell.x+cell.radius) {
                    precondition(image.numberRegion(x:x,y:y)?.id == cell.id)
                }
            }
        }
        print("Butterfly practice sheet",w,h,"cells",cells.count,"scheme ms",millis)
    }

    static func benchmark() throws {
        let w = 1600, h = 2200
        var gray = [UInt8](repeating:255,count:w*h)
        for y in 0..<h {
            for x in 0..<w where y%100 == 99 || x%100 == 99 { gray[y*w+x] = 0 }
        }
        func now() -> Double { ProcessInfo.processInfo.systemUptime }
        let start = now()
        let page = try ColoringRaster(width:w,height:h,gray:gray)
        let prepared = now()
        let labels = page.numberRegions
        let labeled = now()
        precondition(labels.count == 16*22 && page.fill(x:5,y:5,color:blue))
        let filled = now()
        _ = page.takeDirtyRect()
        precondition(page.beginStroke(x:1,y:45,color:red,radius:14,clipped:false))
        page.continueStroke(x:1550,y:65)
        precondition(page.endStroke())
        let preview = page.rendered(in:page.takeDirtyRect()!)
        let drawn = now()
        let bitmap = page.rendered()
        let end = now()
        precondition(!preview.isEmpty && bitmap[5*w+5] == blue && bitmap.count == w*h)
        print(String(format:"Coloring 1600x2200 synthetic seconds: prepare %.4f, number %.4f, fill %.4f, first stroke + patch %.4f, composite %.4f",
                     prepared-start,labeled-prepared,filled-labeled,drawn-filled,end-drawn))
    }
}
