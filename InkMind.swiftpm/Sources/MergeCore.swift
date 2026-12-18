import Foundation

/// A move reads each row or column from its leading edge. Remove paired
/// inputs as they are consumed: a newly printed number cannot merge again.
struct MergeGame: Codable {
    enum Direction: CaseIterable {
        case left, right, up, down

        fileprivate func index(_ line:Int, _ step:Int) -> Int {
            switch self {
            case .left:  return 4*line + step
            case .right: return 4*line + 3-step
            case .up:    return 4*step + line
            case .down:  return 4*(3-step) + line
            }
        }
    }

    /// The render layer can animate the originals independently, even when
    /// two of them share the same destination. This is never persisted.
    struct Motion {
        let start:Int
        let end:Int
        let value:Int
    }

    private struct Position: Codable, Equatable {
        var cells = [Int](repeating:0,count:16)
        var score = 0
        var moves = 0
        var merges = 0
        var seed:UInt32

        // Save the gameplay seed with the board so undoing and repeating an
        // identical move also repeats the placement of the new number.
        mutating func draw(_ count:Int) -> Int {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Int((UInt64(seed) * UInt64(count)) >> 32)
        }

        mutating func spawn() {
            let empty = cells.indices.filter { cells[$0] == 0 }
            guard !empty.isEmpty else { return }
            let destination = empty[draw(empty.count)]
            let value = moves == 0 || draw(10) != 0 ? 2:4
            cells[destination] = value
        }

        var valid:Bool {
            guard cells.count == 16, (0...4_194_304).contains(moves),
                  cells.allSatisfy({ $0 == 0 || ((2...16_777_216).contains($0) && $0.nonzeroBitCount == 1) })
            else { return false }
            let printed = cells.filter { $0 != 0 }
            guard printed.count >= 2, merges == moves+2-printed.count, merges >= 0 else { return false }
            // Two initial 2s and one additional 2 or 4 per legal move.
            let fours = printed.reduce(0,+)/2 - moves - 2
            guard (0...moves).contains(fours) else { return false }
            // When equal tiles combine, their potential increases exactly by
            // the points earned. A 4 that spawned directly earned no points.
            let potential = printed.reduce(0) { $0 + $1 * ($1.trailingZeroBitCount - 1) }
            return score >= 0 && score == potential - 4*fours
        }

        mutating func advance(_ direction:Direction) -> [Motion] {
            var result = [Int](repeating:0,count:16)
            var route = [Motion]()
            var earned = 0
            var combined = 0
            for line in 0..<4 {
                let sources = (0..<4).map { direction.index(line,$0) }.filter { cells[$0] != 0 }
                var read = 0, write = 0
                while read < sources.count {
                    let source = sources[read]
                    let value = cells[source]
                    let destination = direction.index(line,write)
                    result[destination] = value
                    route.append(Motion(start:source,end:destination,value:value))
                    read += 1
                    if read < sources.count, cells[sources[read]] == value {
                        route.append(Motion(start:sources[read],end:destination,value:value))
                        result[destination] = value * 2
                        earned += value * 2
                        combined += 1
                        read += 1
                    }
                    write += 1
                }
            }
            guard cells != result else { return [] }
            cells = result
            score += earned
            merges += combined
            moves += 1
            spawn()
            return route
        }
    }

    let id:UUID
    private var current:Position
    private var previous:Position?

    init() {
        id = UUID()
        current = Position(seed:UInt32.random(in:UInt32.min...UInt32.max))
        current.spawn()
        current.spawn()
    }

    var cells:[Int] { current.cells }
    var score:Int { current.score }
    var moves:Int { current.moves }
    var merges:Int { current.merges }
    var highest:Int { cells.max() ?? 0 }
    var canUndo:Bool { previous != nil }

    var isValid:Bool {
        guard current.valid else { return false }
        guard let previous else { return true }
        guard previous.valid, previous.moves + 1 == moves else { return false }
        return Direction.allCases.contains { direction in
            var trial = previous
            return !trial.advance(direction).isEmpty && trial == current
        }
    }

    var finished:Bool {
        guard current.valid else { return true }
        if cells.contains(0) { return false }
        for i in cells.indices {
            if i%4 < 3 && cells[i] == cells[i+1] { return false }
            if i < 12 && cells[i] == cells[i+4] { return false }
        }
        return true
    }

    @discardableResult
    mutating func move(_ direction:Direction) -> [Motion] {
        guard current.valid else { return [] }
        var candidate = current
        let route = candidate.advance(direction)
        if !route.isEmpty {
            previous = current
            current = candidate
        }
        return route
    }

    @discardableResult
    mutating func undo() -> Bool {
        guard let previous, isValid else { return false }
        current = previous
        self.previous = nil
        return true
    }
}
