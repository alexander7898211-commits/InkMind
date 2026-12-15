import Foundation

/// Coverage is white on black, sampled from the complete text layout.
/// Each pixel has a stable arrival time, so neither the paper nor the lettering flickers.
struct InkMask {
    let width: Int
    let height: Int
    private struct Sample {
        let index: Int32
        let arrival: UInt8
        let amount: UInt8
    }
    private var samples: [Sample] = []

    init(coverage: [UInt8], width: Int, height: Int) {
        precondition(width > 0 && height > 0 && coverage.count == width * height)
        self.width = width
        self.height = height
        let axes = [(1, 0), (0, 1), (1, 1), (1, -1)]
        samples.reserveCapacity(coverage.count / 10)
        for i in coverage.indices where coverage[i] != 0 {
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
            let edge = min(106, max(0, imbalance - 128) * 106 / 768)
            let patch = Self.grain(x / 9, y / 6) % 46
            let fiber = Self.grain(x, y) % 29
            let delay = edge + patch + fiber + y * 12 / height + (255 - Int(coverage[i])) / 16
            samples.append(Sample(index: Int32(i), arrival: UInt8(delay), amount: coverage[i]))
        }
    }

    private static func grain(_ x: Int, _ y: Int) -> Int {
        var seed = (UInt32(x) &* 0x9e3779b1) ^ (UInt32(y) &* 0x85ebca77)
        seed = (seed ^ (seed >> 16)) &* 0x7feb352d
        return Int(seed ^ (seed >> 15))
    }

    /// Quartz image masks use zero for opaque ink and 255 for bare paper.
    func stencil(at fraction: Double) -> Data {
        let front = min(1, max(0, fraction)) * 300
        let density: [Int] = (0..<256).map { arrival in
            let t = min(1, max(0, (front - Double(arrival)) / 92))
            return Int((255 * t * t * (3 - 2 * t)).rounded())
        }
        var result = Data(repeating: 255, count: width * height)
        result.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for pixel in samples {
                let opacity = density[Int(pixel.arrival)] * Int(pixel.amount) / 255
                bytes[Int(pixel.index)] = UInt8(255 - opacity)
            }
        }
        return result
    }
}
