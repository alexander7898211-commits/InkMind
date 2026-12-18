import Foundation

/// A small, offline 16 × 16 → 96 → 10 classifier. See tools/train_digits.py.
/// All points use UIKit coordinates. One call contains all strokes of one cell.
struct SudokuDigits {
    private enum ModelError: Error { case invalidData }
    private let weights: [Float]

    init(data: Data) throws {
        // IMD1, then little-endian float32 rows of W1, b1, W2, b2.
        let count = 96 * 256 + 96 + 10 * 96 + 10
        guard data.count == 4 + count * 4, data.prefix(4).elementsEqual("IMD1".utf8)
        else { throw ModelError.invalidData }
        let bytes = [UInt8](data)
        var values = [Float]()
        values.reserveCapacity(count)
        for i in stride(from: 4, to: bytes.count, by: 4) {
            let low = UInt32(bytes[i]) | (UInt32(bytes[i + 1]) << 8)
            let high = UInt32(bytes[i + 2]) | (UInt32(bytes[i + 3]) << 8)
            let value = Float(bitPattern: low | (high << 16))
            guard value.isFinite, abs(value) < 100 else { throw ModelError.invalidData }
            values.append(value)
        }
        weights = values
    }

    /// Keep the rejection class in the denominator so ambiguous input gets low scores.
    func classify(_ strokes: [[CGPoint]]) -> [(digit: Int, score: Double)] {
        guard let input = Self.raster(strokes) else { return [] }
        let first = layer(input, outputs: 96, offset: 0).map { max(0, $0) }
        let logits = layer(first, outputs: 10, offset: 96 * 257)
        guard let best = logits.max(), best > logits[0] else { return [] }
        let scores = logits.map { exp(Double($0 - best) / 1.5) }
        let sum = scores.reduce(0, +)
        return (1...9).sorted { scores[$0] > scores[$1] }.prefix(3).map {
            (digit: $0, score: scores[$0] / sum)
        }
    }

    private func layer(_ input: [Float], outputs: Int, offset: Int) -> [Float] {
        let bias = offset + input.count * outputs
        return (0..<outputs).map { row in
            var value = weights[bias + row]
            let start = offset + row * input.count
            for i in input.indices {
                value += input[i] * weights[start + i]
            }
            return value
        }
    }

    private static func raster(_ strokes: [[CGPoint]]) -> [Float]? {
        guard strokes.count <= 6 else { return nil }
        let paths = strokes.filter { $0.count > 1 }
        guard paths.reduce(0, { $0 + $1.count }) <= 8192,
              let origin = paths.first?.first else { return nil }
        var x0 = origin.x, x1 = origin.x
        var y0 = origin.y, y1 = origin.y
        var length: CGFloat = 0
        for path in paths {
            var previous = path[0]
            for p in path {
                guard abs(p.x) < 1_000_000, abs(p.y) < 1_000_000 else { return nil }
                x0 = min(p.x, x0)
                x1 = max(p.x, x1)
                y0 = min(p.y, y0)
                y1 = max(p.y, y1)
                length += hypot(p.x - previous.x, p.y - previous.y)
                previous = p
            }
        }
        let width = x1 - x0, height = y1 - y0
        let span = max(width, height)
        // A wide 2 needs a bend. Reject lone slashes, dashes and repeated scribbling.
        // A vertical or slightly tilted 1 is valid without a bend.
        guard height >= 4, width <= 2.2 * height,
              width <= 0.7 * height || length >= 1.12 * hypot(width, height),
              length >= 0.7 * span, length <= 7 * span else { return nil }

        let scale = 12 / span
        let centerX = (x0 + x1) / 2, centerY = (y0 + y1) / 2
        var pixels = [Float](repeating: 0, count: 256)
        // Sample each segment independently. Pen lifts leave no connecting line.
        for path in paths {
            for (p, q) in zip(path, path.dropFirst()) {
                let x = 7.5 + (p.x - centerX) * scale
                let y = 7.5 + (p.y - centerY) * scale
                let dx = (q.x - p.x) * scale
                let dy = (q.y - p.y) * scale
                let steps = max(1, Int(ceil(3 * hypot(dx, dy))))
                for i in 0...steps {
                    let t = CGFloat(i) / CGFloat(steps)
                    let u = x + t * dx, v = y + t * dy
                    // Centers remain in 1.5...13.5, including room for the kernel.
                    let cx = Int(u.rounded()), cy = Int(v.rounded())
                    for py in (cy - 1)...(cy + 1) {
                        for px in (cx - 1)...(cx + 1) {
                            let radius = hypot(CGFloat(px) - u, CGFloat(py) - v)
                            let intensity = min(1, Float(1.35 - radius))
                            let index = 16 * py + px
                            pixels[index] = max(pixels[index], intensity)
                        }
                    }
                }
            }
        }
        return pixels
    }
}
