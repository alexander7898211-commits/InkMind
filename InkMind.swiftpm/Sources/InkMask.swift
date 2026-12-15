import Foundation

/// Advance only while the sheet is on screen. A slow first layout or a suspended
/// app must not skip the reveal when the next display refresh arrives.
struct InkPlayback {
    enum Phase { case absorb, reveal, still }
    let phase: Phase
    private var lastFrame: Double?
    private var elapsed = 0.0
    private let duration: Double
    private let pause: Double

    init(_ phase: Phase) {
        self.phase = phase
        duration = phase == .absorb ? 0.88 : 2.4
        pause = phase == .absorb ? 0.13 : 0
    }

    var finished: Bool { phase == .still || elapsed >= duration + pause }
    var fraction: Double {
        if phase == .still { return 1 }
        let progress = min(1, elapsed / duration)
        return phase == .absorb ? 1 - progress : progress
    }

    mutating func tick(_ timestamp: Double) {
        if let lastFrame { elapsed += min(0.08, max(0, timestamp - lastFrame)) }
        lastFrame = timestamp
    }
}

/// Coverage is white on black, sampled from the complete text layout.
/// Each pixel has a stable arrival time, so neither the paper nor the lettering flickers.
struct InkMask {
    let width: Int
    let height: Int
    private struct Sample {
        let index: Int32
        let arrival: Int16
        let amount: UInt8
    }
    private var samples: [Sample] = []

    init(coverage: [UInt8], width: Int, height: Int,
         continuing previous: InkMask? = nil, progress: Double = 0) {
        precondition(width > 0 && height > 0 && coverage.count == width * height)
        self.width = width
        self.height = height
        let axes = [(1, 0), (0, 1), (1, 1), (1, -1)]
        samples.reserveCapacity(coverage.count / 10)
        // Both plates are sorted by pixel index. Preserve the ink already on
        // paper as more words arrive, including partially formed strokes.
        let old = previous?.width == width ? previous?.samples ?? [] : []
        let shift = Int((min(1, max(0, progress)) * 300).rounded())
        var cursor = 0
        for i in coverage.indices where coverage[i] != 0 {
            while cursor < old.count && Int(old[cursor].index) < i { cursor += 1 }
            if cursor < old.count && Int(old[cursor].index) == i {
                let arrival = Int16(max(-92, Int(old[cursor].arrival) - shift))
                samples.append(Sample(index: Int32(i), arrival: arrival, amount: coverage[i]))
                continue
            }
            let x = i % width
            let y = i / width

            // Estimate the distance to the middle of this pen stroke along its narrowest axis.
            func reach(_ dx: Int, _ dy: Int) -> Int {
                var total = 0
                for n in 1...8 {
                    let u = x + n * dx, v = y + n * dy
                    if u < 0 || v < 0 || u >= width || v >= height { break }
                    let value = Int(coverage[v * width + u])
                    total += value
                    if value < 128 { break }
                }
                return total
            }
            var thickness = Int.max, imbalance = 0
            for (dx, dy) in axes {
                let left = reach(-dx, -dy)
                let right = reach(dx, dy)
                let measured = (left + right + Int(coverage[i])) * (dy == 0 || dx == 0 ? 10 : 14)
                if measured < thickness {
                    thickness = measured
                    imbalance = abs(left - right)
                }
            }

            // Fine grain breaks up the initial hairlines. Broader patches fill at different speeds.
            let edge = min(90, max(0, imbalance - 128) * 90 / 768)
            let patch = Self.pool(x, y)
            let fiber = Self.grain(x, y) % 17
            let wave = x * 18 / width + y * 12 / height
            let delay = edge + patch + fiber + wave + (255 - Int(coverage[i])) / 16
            samples.append(Sample(index: Int32(i), arrival: Int16(delay), amount: coverage[i]))
        }
    }

    // Interpolate irregular pools of ink across strokes. Adjacent fibers fill
    // together, without laying a regular grid or a horizontal wipe over the page.
    private static func pool(_ x: Int, _ y: Int) -> Int {
        let u = x / 43, v = y / 23
        let a = x % 43, b = y % 23
        func row(_ k: Int) -> Int {
            (grain(u, k) % 57) * (43 - a) + (grain(u + 1, k) % 57) * a
        }
        return (row(v) * (23 - b) + row(v + 1) * b) / (43 * 23)
    }

    private static func grain(_ x: Int, _ y: Int) -> Int {
        var seed = (UInt32(x) &* 0x9e3779b1) ^ (UInt32(y) &* 0x85ebca77)
        seed = (seed ^ (seed >> 16)) &* 0x7feb352d
        return Int(seed ^ (seed >> 15))
    }

    /// Quartz image masks use zero for opaque ink and 255 for bare paper.
    func stencil(at fraction: Double) -> Data {
        let front = min(1, max(0, fraction)) * 300
        let density: [Int] = (-92..<256).map { arrival in
            let t = min(1, max(0, (front - Double(arrival)) / 92))
            return Int((255 * t * t * (3 - 2 * t)).rounded())
        }
        var result = Data(repeating: 255, count: width * height)
        result.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for pixel in samples {
                let opacity = density[Int(pixel.arrival) + 92] * Int(pixel.amount) / 255
                bytes[Int(pixel.index)] = UInt8(255 - opacity)
            }
        }
        return result
    }
}
