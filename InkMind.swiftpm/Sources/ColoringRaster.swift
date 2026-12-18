import Foundation

/// One page, in top-down source pixels. The line art is immutable. Only the
/// opaque paint below it is saved (RGBA bytes, 0xAABBGGRR on Apple hardware).
/// Create off the main thread, then hand ownership to the editor.
final class ColoringRaster {
    enum Failure: LocalizedError {
        case invalidPage
        var errorDescription: String? { "Не удалось открыть лист. Проверьте размер и данные рисунка." }
    }

    let width: Int
    let height: Int
    let gray: [UInt8]
    private let labels: [UInt32]
    private let paintable: Int
    private(set) var paint: [UInt32]
    private var colored = 0
    private var dirty = CGRect.null
    private var numbered: [NumberRegion]?
    private var numberLookup = [Int:Int]()
    private static let white = UInt32.max
    private static let opaque: UInt32 = 0xff00_0000
    private static let regionMask: UInt32 = 0x7fff_ffff
    private static let maxPixels = 4_500_000
    var isEmpty: Bool { colored == 0 }
    var coloredFraction: Double { paintable == 0 ? 0 : Double(colored) / Double(paintable) }

    init(width: Int, height: Int, gray: [UInt8], paint: [UInt32]? = nil) throws {
        guard (1...8192).contains(width), (1...8192).contains(height),
              width * height <= Self.maxPixels, gray.count == width * height,
              paint == nil || paint?.count == gray.count else { throw Failure.invalidPage }
        self.width = width
        self.height = height
        self.gray = gray
        let map = Self.regions(gray, width, height)
        labels = map.labels
        paintable = map.count
        self.paint = paint ?? [UInt32](repeating:Self.white,count:gray.count)
        if paint != nil {
            for i in gray.indices {
                let value = labels[i] == 0 ? Self.white : self.paint[i] | Self.opaque
                if value != self.paint[i] { self.paint[i] = value }
                if value != Self.white { colored += 1 }
            }
        }
        dirty = CGRect(x:0,y:0,width:width,height:height)
    }

    // MARK: - Fixed connected components

    private static func root(_ start: UInt32, _ parent: inout [UInt32]) -> UInt32 {
        var id = start
        while parent[Int(id)] != id {
            let grandparent = parent[Int(parent[Int(id)])]
            parent[Int(id)] = grandparent
            id = grandparent
        }
        return id
    }

    /// Close short breaks between opposing dark endpoints in the *selection*
    /// mask, without thickening the printed contours. Four-way connectivity
    /// stops paint from passing between two diagonally adjacent black pixels.
    private static func regions(_ g:[UInt8], _ w:Int, _ h:Int) -> (labels:[UInt32], count:Int) {
        var ids = [UInt32](repeating:0,count:g.count)
        var parent: [UInt32] = [0]
        let wall: UInt8 = 185
        for y in 0..<h {
            for x in 0..<w {
                let i = y*w+x
                guard g[i] >= wall else { continue }
                if x > 0 && x+1 < w && y > 0 && y+1 < h {
                    let l = g[i-1] < wall, r = g[i+1] < wall
                    let u = g[i-w] < wall, d = g[i+w] < wall
                    if !l && !r && ((u && d) ||
                        (u && y+2 < h && g[i+2*w] < wall) ||
                        (d && y >= 2 && g[i-2*w] < wall)) { continue }
                    if !u && !d && ((l && r) ||
                        (l && x+2 < w && g[i+2] < wall) ||
                        (r && x >= 2 && g[i-2] < wall)) { continue }
                }
                let left:UInt32 = x > 0 ? ids[i-1] : 0
                let up:UInt32 = y > 0 ? ids[i-w] : 0
                if left == 0 && up == 0 {
                    ids[i] = UInt32(parent.count)
                    parent.append(ids[i])
                } else if left == 0 || up == 0 || left == up {
                    ids[i] = max(left,up)
                } else {
                    let a = root(left,&parent), b = root(up,&parent)
                    ids[i] = min(a,b)
                    parent[Int(max(a,b))] = ids[i]
                }
            }
        }
        // Parent indices never increase, so one forward pass resolves chains.
        for j in parent.indices { parent[j] = parent[Int(parent[j])] }
        var count = 0
        for i in ids.indices where ids[i] != 0 {
            ids[i] = parent[Int(ids[i])]
            count += 1
        }
        // Continue color under the anti-aliased fringe, but never let these
        // added edge pixels join regions or serve as new fill seeds.
        let edge:UInt32 = 0x8000_0000
        for i in ids.indices where g[i] > 0 && ids[i] == 0 {
            let x = i % w
            var nearest:UInt32 = 0
            var brightness:UInt8 = 0
            func consider(_ j:Int) {
                if ids[j] != 0 && ids[j] < edge && g[j] > brightness {
                    nearest = ids[j]
                    brightness = g[j]
                }
            }
            if x > 0 { consider(i-1) }
            if x+1 < w { consider(i+1) }
            if i >= w { consider(i-w) }
            if i+w < ids.count { consider(i+w) }
            if nearest != 0 { ids[i] = nearest | edge; count += 1 }
        }
        return (ids,count)
    }

    private func regionID(x:Int,y:Int) -> UInt32 {
        guard x >= 0, x < width, y >= 0, y < height else { return 0 }
        let id = labels[y*width+x]
        return id <= Self.regionMask ? id : 0
    }

    // MARK: - Compact reversible history

    /// Pixel XOR is its own inverse. A fill of any one solid color needs two
    /// words per run, and a worst-case noisy page needs at most one per pixel.
    private struct Delta {
        var words = [UInt32]()
        var next = 0
        var pending:UInt32 = 0
        var length = 0
        var extent = CGRect.null
        var cost: Int { words.capacity * MemoryLayout<UInt32>.stride }

        mutating func flush() {
            if length > 2 {
                words.append(0x4000_0000 | UInt32(length))
                words.append(pending)
            } else if length > 0 {
                words.append(pending)
                if length == 2 { words.append(pending) }
            }
            length = 0
        }

        mutating func add(_ i:Int, _ xor:UInt32) {
            if i != next || pending != xor {
                flush()
                if i > next { words.append(0x8000_0000 | UInt32(i-next)) }
                pending = xor
            }
            length += 1
            next = i+1
        }
    }

    private var past = [Delta]()
    private var future = [Delta]()
    private var historyBytes = 0
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    private func commit(_ edit:inout Delta) -> Bool {
        edit.flush()
        guard !edit.words.isEmpty else { return false }
        for item in future { historyBytes -= item.cost }
        future.removeAll()
        historyBytes += edit.cost
        past.append(edit)
        while past.count > 1 && (historyBytes > 32*1024*1024 || past.count > 96) {
            historyBytes -= past.removeFirst().cost
        }
        return true
    }

    @inline(__always) private func assign(_ value:UInt32, at i:Int) {
        if paint[i] == Self.white { colored += 1 }
        if value == Self.white { colored -= 1 }
        paint[i] = value
    }

    private func apply(_ edit:Delta) {
        var i = 0, p = 0
        while p < edit.words.count {
            let token = edit.words[p]
            p += 1
            if token & 0x8000_0000 != 0 {
                i += Int(token & 0x7fff_ffff)
            } else if token & 0x4000_0000 != 0 {
                let stop = i + Int(token & 0x3fff_ffff)
                let xor = edit.words[p]
                p += 1
                while i < stop { assign(paint[i] ^ xor,at:i); i += 1 }
            } else {
                assign(paint[i] ^ token,at:i)
                i += 1
            }
        }
        dirty = dirty.union(edit.extent)
    }

    @discardableResult func undo() -> Bool {
        endStroke()
        guard let edit = past.popLast() else { return false }
        apply(edit)
        future.append(edit)
        return true
    }

    @discardableResult func redo() -> Bool {
        endStroke()
        guard let edit = future.popLast() else { return false }
        apply(edit)
        past.append(edit)
        return true
    }

    // MARK: - Fill and clear

    @discardableResult func fill(x:Int,y:Int,color:UInt32) -> Bool {
        let id = regionID(x:x,y:y)
        guard id != 0 else { return false }
        return replace(region:id,with:color | Self.opaque)
    }

    @discardableResult func clear() -> Bool {
        endStroke()
        guard !isEmpty else { return false }
        return replace(region:0,with:Self.white)
    }

    private func replace(region:UInt32, with color:UInt32) -> Bool {
        endStroke()
        var edit = Delta()
        var x0 = width, x1 = -1, y0 = height, y1 = -1
        for y in 0..<height {
            let row = y*width
            for x in 0..<width {
                let i = row+x
                if region != 0 && labels[i] & Self.regionMask != region { continue }
                guard paint[i] != color else { continue }
                edit.add(i,paint[i] ^ color)
                assign(color,at:i)
                x0 = min(x0,x); x1 = max(x1,x)
                y0 = min(y0,y); y1 = y
            }
        }
        guard x1 >= x0 else { return false }
        edit.extent = CGRect(x:x0,y:y0,width:x1-x0+1,height:y1-y0+1)
        dirty = dirty.union(edit.extent)
        return commit(&edit)
    }

    // MARK: - Painting

    private struct Stroke {
        var x:Double, y:Double, pressure:Double
        let color:UInt32, region:UInt32
        let radius:Double, opacity:Double, softness:Double
        var extent = CGRect.null
    }
    private var stroke: Stroke?
    // Allocated once on the first brush stroke. The high byte stores maximum
    // coverage for this stroke. Low bytes store the color before it began.
    private var originals = [UInt32]()
    private var rowStart = [Int]()
    private var rowEnd = [Int]()

    @discardableResult
    func beginStroke(x:Double,y:Double,color:UInt32,radius:Double,opacity:Double = 1,
                     pressure:Double = 1,clipped:Bool = true,softness:Double = 0.3) -> Bool {
        endStroke()
        guard x >= 0, x < Double(width), y >= 0, y < Double(height),
              radius.isFinite, radius > 0, pressure.isFinite, opacity.isFinite,
              opacity > 0, softness.isFinite else { return false }
        let id = clipped ? regionID(x:Int(x),y:Int(y)) : 0
        guard !clipped || id != 0 else { return false }
        if originals.isEmpty {
            originals = [UInt32](repeating:0,count:paint.count)
            rowStart = [Int](repeating:width,count:height)
            rowEnd = [Int](repeating:-1,count:height)
        }
        var current = Stroke(x:x,y:y,pressure:max(0,min(1,pressure)),color:color | Self.opaque,region:id,
                             radius:min(512,max(0.5,radius)),opacity:min(1,opacity),
                             softness:max(0,min(1,softness)))
        _ = dab(&current)
        stroke = current
        return true
    }

    @discardableResult
    func continueStroke(x:Double,y:Double,pressure:Double = 1) -> Bool {
        guard var current = stroke, x.isFinite, y.isFinite, pressure.isFinite else { return false }
        let ox = current.x, oy = current.y, op = current.pressure
        let pad = current.radius+1
        let dx = max(-pad,min(Double(width)+pad,x))-ox
        let dy = max(-pad,min(Double(height)+pad,y))-oy
        let dp = max(0,min(1,pressure))-op
        let spacing = max(0.6,current.radius*(0.12 + 0.20*min(op,op+dp)))
        let samples = max(1,Int(ceil(hypot(dx,dy)/spacing)))
        var changed = false
        for i in 1...samples {
            let t = Double(i)/Double(samples)
            current.x = ox + t*dx
            current.y = oy + t*dy
            current.pressure = op + t*dp
            if dab(&current) { changed = true }
        }
        stroke = current
        return changed
    }

    private func dab(_ brush:inout Stroke) -> Bool {
        let radius = brush.radius*(0.3 + 0.7*brush.pressure)
        let outer = radius+0.5
        let inner = max(0,radius*(1-brush.softness)-0.5)
        let flow = 255*brush.opacity*(0.2+0.8*brush.pressure)
        let x0 = max(0,Int(floor(brush.x-outer))), x1 = min(width,Int(ceil(brush.x+outer)))
        let y0 = max(0,Int(floor(brush.y-outer))), y1 = min(height,Int(ceil(brush.y+outer)))
        guard x0 < x1, y0 < y1 else { return false }
        var changed = false
        for y in y0..<y1 {
            let dy = Double(y)+0.5-brush.y
            let remaining = outer*outer - dy*dy
            if remaining <= 0 { continue }
            let row = y*width
            var start = width, end = -1
            for x in x0..<x1 {
                let dx = Double(x)+0.5-brush.x
                if dx*dx >= remaining { continue }
                let i = row+x
                guard labels[i] != 0, brush.region == 0 || labels[i] & Self.regionMask == brush.region else { continue }
                let length2 = dx*dx + dy*dy
                let t = length2 <= inner*inner ? 1 : (outer - sqrt(length2))/(outer - inner)
                let alpha = UInt32(max(0,min(255,flow*t*t*(3-2*t)+0.5)))
                let saved = originals[i]
                guard alpha > saved >> 24 else { continue }
                let original = saved == 0 ? paint[i] : saved | Self.opaque
                if original == brush.color { continue }
                originals[i] = (alpha << 24) | (original & 0x00ff_ffff)
                let value = Self.mix(original,brush.color,alpha)
                assign(value,at:i)
                start = min(start,x); end = x
            }
            if start <= end {
                rowStart[y] = min(rowStart[y],start)
                rowEnd[y] = max(rowEnd[y],end)
                changed = true
            }
        }
        if changed {
            let box = CGRect(x:x0,y:y0,width:x1-x0,height:y1-y0)
            brush.extent = brush.extent.union(box)
            dirty = dirty.union(box)
        }
        return changed
    }

    @inline(__always)
    private static func mix(_ old:UInt32,_ color:UInt32,_ alpha:UInt32) -> UInt32 {
        if alpha == 255 { return color }
        let back = 255-alpha
        let r = ((old & 255)*back + (color & 255)*alpha + 127)/255
        let g = (((old >> 8) & 255)*back + ((color >> 8) & 255)*alpha + 127)/255
        let b = (((old >> 16) & 255)*back + ((color >> 16) & 255)*alpha + 127)/255
        return Self.opaque | r | (g << 8) | (b << 16)
    }

    @discardableResult func endStroke() -> Bool { finishStroke(cancel:false) }
    @discardableResult func cancelStroke() -> Bool { finishStroke(cancel:true) }

    private func finishStroke(cancel:Bool) -> Bool {
        guard let current = stroke else { return false }
        stroke = nil
        guard !current.extent.isNull else { return false }
        var edit = Delta()
        edit.extent = current.extent
        for y in Int(current.extent.minY)..<Int(current.extent.maxY) where rowEnd[y] >= rowStart[y] {
            for x in rowStart[y]...rowEnd[y] {
                let i = y*width+x
                let saved = originals[i]
                guard saved != 0 else { continue }
                originals[i] = 0
                let previous = saved | Self.opaque
                if previous == paint[i] { continue }
                if cancel { assign(previous,at:i) }
                else { edit.add(i,previous ^ paint[i]) }
            }
            rowStart[y] = width
            rowEnd[y] = -1
        }
        if cancel { dirty = dirty.union(current.extent); return true }
        return commit(&edit)
    }

    // MARK: - Display and export

    func takeDirtyRect() -> CGRect? {
        guard !dirty.isNull else { return nil }
        defer { dirty = .null }
        return dirty
    }

    @inline(__always)
    private func composite(_ i:Int) -> UInt32 {
        let level = UInt32(gray[i])
        if level == 255 { return paint[i] }
        if level == 0 { return Self.opaque }
        let color = paint[i]
        let r = ((color & 255)*level + 127)/255
        let g = (((color >> 8) & 255)*level + 127)/255
        let b = (((color >> 16) & 255)*level + 127)/255
        return Self.opaque | r | (g << 8) | (b << 16)
    }

    private func clippedBounds(_ rect:CGRect) -> (x:Range<Int>,y:Range<Int>)? {
        guard !rect.isNull, !rect.isEmpty, rect.minX.isFinite, rect.minY.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite,
              rect.minX < CGFloat(width), rect.minY < CGFloat(height), rect.maxX > 0, rect.maxY > 0 else { return nil }
        let x0 = Int(max(0,rect.minX)), y0 = Int(max(0,rect.minY))
        let x1 = Int(min(CGFloat(width),rect.maxX).rounded(.up))
        let y1 = Int(min(CGFloat(height),rect.maxY).rounded(.up))
        guard x0 < x1 && y0 < y1 else { return nil }
        return (x0..<x1,y0..<y1)
    }

    func rendered() -> [UInt32] { rendered(in:CGRect(x:0,y:0,width:width,height:height)) }

    func rendered(in rect:CGRect) -> [UInt32] {
        guard let bounds = clippedBounds(rect) else { return [] }
        var result = [UInt32]()
        result.reserveCapacity(bounds.x.count*bounds.y.count)
        for y in bounds.y {
            let offset = y*width
            for x in bounds.x { result.append(composite(offset+x)) }
        }
        return result
    }

    func copyRendered(into buffer:UnsafeMutableBufferPointer<UInt32>, in rect:CGRect) {
        guard buffer.count >= paint.count, let bounds = clippedBounds(rect) else { return }
        for y in bounds.y {
            let offset = y*width
            for x in bounds.x { buffer[offset+x] = composite(offset+x) }
        }
    }
}

extension ColoringRaster {
    /// x and y are zero-based pixel indices. A square of half-width radius fits
    /// inside the region, so no digit needs to cover the printed contour.
    struct NumberRegion: Hashable, Codable {
        let id:Int
        let x:Int
        let y:Int
        let radius:Int
        let area:Int
        // Optional for decoding older files. The raster rebuilds those once.
        var tone:Int?
        var referenceNumber:Int?
        var referenceCount:Int?

        func number(paletteCount:Int) -> Int {
            guard paletteCount > 0 else { return 0 }
            if referenceCount == paletteCount, let referenceNumber,
               (1...paletteCount).contains(referenceNumber) { return referenceNumber }
            // The decorative scheme uses twelve steps. Preserve endpoints
            // when the same drawing is opened under a smaller palette.
            let step = min(12,max(1,tone ?? 1))-1
            let last = paletteCount-1
            return 1 + (last/11)*step + ((last%11)*step+5)/11
        }
    }

    var numberRegions: [NumberRegion] {
        if let numbered { return numbered }
        let list = findNumberRegions()
        install(list)
        return list
    }

    private func install(_ list:[NumberRegion]) {
        numberLookup.removeAll(keepingCapacity:true)
        for (index,region) in list.enumerated() { numberLookup[region.id] = index }
        numbered = list
    }

    /// Restored labels are hints, never a source of unchecked pixel offsets.
    @discardableResult
    func restoreNumberRegions(_ saved:[NumberRegion]) -> Bool {
        guard !saved.isEmpty, saved.count <= paintable/60 else { return false }
        var known = Set<Int>()
        var total = 0
        for r in saved {
            guard r.id > 0, r.id <= paint.count, known.insert(r.id).inserted,
                  let tone = r.tone, (1...12).contains(tone),
                  r.radius >= 4, r.radius <= min(width,height)/2,
                  r.x >= r.radius, r.x < width-r.radius,
                  r.y >= r.radius, r.y < height-r.radius,
                  r.area >= 60, r.area <= paintable-total,
                  Int(regionID(x:r.x,y:r.y)) == r.id else { return false }
            if r.referenceNumber != nil || r.referenceCount != nil {
                guard let count = r.referenceCount, (1...256).contains(count),
                      let number = r.referenceNumber, (1...count).contains(number) else { return false }
            }
            total += r.area
        }
        install(saved)
        return true
    }

    private struct Samples {
        var red = 0, green = 0, blue = 0, count = 0

        mutating func add(_ pixel:UInt32) {
            red += Int(pixel & 255)
            green += Int((pixel >> 8) & 255)
            blue += Int((pixel >> 16) & 255)
            count += 1
        }

        func nearest(_ palette:[UInt32]) -> Int {
            let r = Double(red)/Double(count)
            let g = Double(green)/Double(count)
            let b = Double(blue)/Double(count)
            var best = Double.infinity, number = 1
            for (index,color) in palette.enumerated() {
                let cr = Double(color & 255)
                let dr = r-cr
                let dg = g-Double((color >> 8) & 255)
                let db = b-Double((color >> 16) & 255)
                // Red-mean weighted RGB distance. In an exact tie prefer
                // the first swatch, matching the canvas selection order.
                let bias = (r+cr)/512
                let distance = (2+bias)*dr*dr + 4*dg*dg + (3-bias)*db*db
                if distance < best { best = distance; number = index+1 }
            }
            return number
        }
    }

    /// Use a registered full-color companion image in the same RGBA order
    /// as paint. No image content is retained or copied into the artwork.
    @discardableResult
    func assignNumbers(from reference:[UInt32], palette:[UInt32]) -> Bool {
        guard reference.count == labels.count, (1...256).contains(palette.count),
              palette.allSatisfy({ $0 >> 24 == 255 }) else { return false }
        var list = numberRegions
        guard !list.isEmpty else { return false }
        var samples = [Samples](repeating:Samples(),count:list.count)
        // Leave a one-pixel buffer inside each cell to avoid sampling the
        // printed border. Averaging the interior also tolerates gradients
        // and a specular highlight over the number's exact anchor.
        for i in labels.indices {
            guard reference[i] >> 24 == 255 else { return false }
            let id = labels[i]
            guard id != 0, id <= Self.regionMask, i >= width, i+width < labels.count,
                  labels[i-1] == id, labels[i+1] == id,
                  labels[i-width] == id, labels[i+width] == id,
                  i%width != 0, i%width != width-1,
                  let slot = numberLookup[Int(id)] else { continue }
            samples[slot].add(reference[i])
        }
        for i in list.indices {
            guard samples[i].count > 0 else { return false }
            list[i].referenceNumber = samples[i].nearest(palette)
            list[i].referenceCount = palette.count
        }
        install(list)
        return true
    }

    func numberRegion(x:Int,y:Int) -> NumberRegion? {
        let id = regionID(x:x,y:y)
        guard id != 0 else { return nil }
        if numbered == nil { _ = numberRegions }
        guard let index = numberLookup[Int(id)] else { return nil }
        return numbered?[index]
    }

    func isColored(_ region:NumberRegion) -> Bool {
        guard region.id > 0, Int(regionID(x:region.x,y:region.y)) == region.id else { return false }
        return paint[region.y*width+region.x] != Self.white
    }

    @discardableResult
    func fill(x:Int,y:Int,color:UInt32,number:Int,paletteCount:Int) -> Bool {
        guard number > 0, number <= paletteCount, let region = numberRegion(x:x,y:y),
              region.number(paletteCount:paletteCount) == number else { return false }
        return fill(x:x,y:y,color:color)
    }

    private struct Peak {
        var depth = 0
        var sx = 0
        var sy = 0
        var samples = 0
        var area = 0
        var best = Double.infinity
        var x = 0
        var y = 0
        var sumX = 0, sumY = 0
        var left = Int.max, right = 0, top = Int.max, bottom = 0

        mutating func include(_ x:Int,_ y:Int) {
            area += 1
            sumX += x
            sumY += y
            left = min(left,x); right = max(right,x)
            top = min(top,y); bottom = max(bottom,y)
        }

        // A decorative guide for pages without a color original. Use the
        // actual center of mass (even when outside a crescent), not the
        // label anchor. Mirrored features then get the same swatch.
        func tone(width:Int,height:Int) -> Int {
            let footprint = Double(area)/Double(width*height)
            let wide = Double(right-left+1)/Double(width)
            let tall = Double(bottom-top+1)/Double(height)
            if wide > 0.84 && tall > 0.84 { return 1 }
            if footprint > 0.11 && (wide > 0.76 || tall > 0.76) { return 2 }
            let cx = (Double(sumX)/Double(area)+0.5)/Double(width)
            let cy = (Double(sumY)/Double(area)+0.5)/Double(height)
            let flank = 2*abs(cx-0.5)
            let compactness = Double(depth*depth)/Double(area)
            let weight = Double(depth)/Double(min(width,height))
            // Reserve the darkest pair for small accents and fine strokes.
            if footprint < 0.00042 || weight < 0.005 {
                return compactness < 0.10 || cy > 0.67 ? 12 : 11
            }
            // Four broad color families across the page, bent slightly at
            // the sides. Give thin or recessed neighbors the richer shade
            // of their pair rather than jumping to an unrelated hue.
            let band = min(3,max(0,Int((cy+0.12*(flank-0.5))*4)))
            let shade = compactness < 0.084 || weight < 0.018 || (footprint < 0.017 && flank > 0.62)
            return 3 + band*2 + (shade ? 1 : 0)
        }
    }

    /// Two-pass chessboard distance transform. A region's centroid can lie in
    /// a hole or on a neighboring leaf. Pick the deepest *actual* pixel nearest
    /// the center of the maximum-clearance plateau instead.
    private func findNumberRegions() -> [NumberRegion] {
        let w = width, h = height
        guard w >= 9, h >= 9, paintable >= 60 else { return [] }
        var depth = [UInt16](repeating:0,count:labels.count)
        for y in 0..<h {
            for x in 0..<w {
                let i = y*w+x
                if labels[i] == 0 || labels[i] > Self.regionMask { continue }
                if x == 0 || x == w-1 || y == 0 || y == h-1 {
                    depth[i] = 1
                } else {
                    let a = min(depth[i-1],depth[i-w])
                    let b = min(depth[i-w-1],depth[i-w+1])
                    depth[i] = min(a,b)+1
                }
            }
        }
        var indices = [UInt32:Int]()
        var peaks = [Peak]()
        for y in stride(from:h-2,through:1,by:-1) {
            for x in stride(from:w-2,through:1,by:-1) {
                let i = y*w+x
                if depth[i] <= 1 { continue }
                let a = min(depth[i+1],depth[i+w])
                let b = min(depth[i+w-1],depth[i+w+1])
                let d = min(depth[i],min(a,b)+1)
                depth[i] = d
                if d < 5 { continue }
                let id = labels[i]
                let slot:Int
                if let k = indices[id] { slot = k }
                else {
                    slot = peaks.count
                    indices[id] = slot
                    peaks.append(Peak())
                }
                guard d >= peaks[slot].depth else { continue }
                if d > peaks[slot].depth { peaks[slot] = Peak(depth:Int(d)) }
                peaks[slot].samples += 1
                peaks[slot].sx += x
                peaks[slot].sy += y
            }
        }
        guard !indices.isEmpty else { return [] }
        for i in labels.indices {
            guard let slot = indices[labels[i]] else { continue }
            let x = i%w, y = i/w
            peaks[slot].include(x,y)
            guard depth[i] == peaks[slot].depth else { continue }
            let dx = Double(x) - Double(peaks[slot].sx)/Double(peaks[slot].samples)
            let dy = Double(y) - Double(peaks[slot].sy)/Double(peaks[slot].samples)
            let score = dx*dx + dy*dy
            if score < peaks[slot].best {
                peaks[slot].x = x
                peaks[slot].y = y
                peaks[slot].best = score
            }
        }
        return indices.compactMap { entry -> NumberRegion? in
            let peak = peaks[entry.value]
            guard peak.area >= 60 else { return nil }
            return NumberRegion(id:Int(entry.key),x:peak.x,y:peak.y,radius:peak.depth-1,area:peak.area,
                                tone:peak.tone(width:w,height:h))
        }.sorted { $0.id < $1.id }
    }
}
