import Foundation
import CoreGraphics

// Compile with SudokuDigits.swift and pass SudokuDigits.bin as argv[1].
@main
struct DigitTests {
    // Each inner array holds alternating X/Y coordinates of one stroke.
    static let samples: [(Int, [[Int]])] = [
        (1, [[12, 0, 12, 32]]),
        (1, [[6, 12, 17, 1, 16, 33], [8, 33, 24, 33]]),
        (2, [[1, 8, 4, 3, 10, 0, 16, 1, 21, 7, 19, 13, 1, 32, 23, 31]]),
        (3, [[1, 4, 7, 0, 14, 0, 19, 3, 20, 7, 18, 12, 9, 15, 17, 16, 21, 20, 21, 25, 16, 31, 7, 32, 1, 28]]),
        (4, [[15, 1, 1, 21, 23, 21], [15, 1, 15, 33]]),
        (4, [[2, 0, 0, 18, 18, 19], [19, 0, 18, 32]]),
        (5, [[5, 1, 1, 15, 8, 12, 16, 13, 21, 18, 21, 24, 18, 29, 11, 32, 5, 31, 1, 28], [5, 1, 23, 1]]),
        (6, [[16, 0, 9, 5, 3, 14, 1, 21, 3, 28, 8, 32, 14, 32, 19, 27, 21, 21, 17, 15, 12, 14, 7, 15, 2, 22]]),
        (7, [[1, 1, 22, 0, 8, 32]]),
        (7, [[2, 4, 2, 0, 23, 1, 8, 32], [7, 15, 22, 15]]),
        (8, [[10, 15, 3, 10, 2, 6, 5, 1, 12, 0, 18, 2, 20, 6, 17, 12, 10, 15, 3, 19, 0, 25, 3, 30, 10, 32, 18, 31, 21, 26, 19, 21, 10, 15]]),
        (9, [[18, 9, 15, 2, 9, 0, 3, 2, 0, 8, 2, 14, 8, 16, 14, 15, 18, 9, 18, 17, 16, 24, 11, 30, 3, 32]]),
        (9, [[21, 8, 17, 2, 9, 0, 3, 3, 1, 8, 4, 14, 11, 16, 17, 14, 21, 8], [21, 4, 20, 32]])
    ]

    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let model = try SudokuDigits(data: data)
        precondition((try? SudokuDigits(data: Data(data.dropLast()))) == nil)
        var bad = data
        bad[0] = 0
        precondition((try? SudokuDigits(data: bad)) == nil)
        bad = data
        bad.replaceSubrange(4..<8, with: [255, 255, 255, 255])
        precondition((try? SudokuDigits(data: bad)) == nil)

        let shears: [CGFloat] = [-0.12, 0, 0.12]
        for (target, paths) in samples {
            for shear in shears {
                let strokes = paths.map { path in
                    stride(from: 0, to: path.count, by: 2).map { i -> CGPoint in
                        let y = CGFloat(path[i + 1])
                        let x = CGFloat(path[i]) + y * shear
                        return CGPoint(x: 117 + x * 0.75, y: 48 + y * 0.75)
                    }
                }
                let guesses = model.classify(strokes)
                precondition(guesses.count == 3 && guesses[0].digit == target, "Missed \(target), shear \(shear)")
                precondition(Set(guesses.map { $0.digit }).count == 3)
                precondition(guesses.allSatisfy { (1...9).contains($0.digit) && (0.0...1.0).contains($0.score) })
                precondition(guesses[0].score >= guesses[1].score && guesses[1].score >= guesses[2].score)
                if shear == 0 { precondition(guesses[0].score >= 0.72) }
            }
        }
        let rejected: [[[CGPoint]]] = [
            [], [[]], [[CGPoint(x: 0, y: 0)]], [[CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)]],
            [[CGPoint(x: 0, y: 0), CGPoint(x: 32, y: 3)]], [[CGPoint(x: 0, y: 0), CGPoint(x: 17, y: 17)]],
            [[CGPoint(x: 0, y: 0), CGPoint(x: CGFloat.nan, y: 12)]],
            [[CGPoint(x: 0, y: 0), CGPoint(x: 12, y: CGFloat.infinity)]],
            [Array(repeating: CGPoint(x: 0, y: 0), count: 8193)],
            [[CGPoint(x: 12, y: 0), CGPoint(x: 22, y: 4), CGPoint(x: 24, y: 15),
              CGPoint(x: 22, y: 27), CGPoint(x: 12, y: 31), CGPoint(x: 2, y: 27),
              CGPoint(x: 0, y: 15), CGPoint(x: 2, y: 4), CGPoint(x: 12, y: 0)]],
            [[CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 20)], [CGPoint(x: 20, y: 0), CGPoint(x: 0, y: 20)]]
        ]
        for strokes in rejected { precondition(model.classify(strokes).isEmpty) }
        print("Sudoku offline digits passed", samples.count * shears.count, "trajectories and", rejected.count, "rejections")
    }
}
