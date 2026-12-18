import Foundation

private enum SudokuFailure: LocalizedError {
    case pack, board, save

    var errorDescription: String? {
        switch self {
        case .pack: return "Не удалось открыть набор судоку."
        case .board: return "У этой задачи нет единственного решения."
        case .save: return "Не удалось прочитать сохранённую игру."
        }
    }
}

/// One byte per square in memory. Only the selected puzzle needs solving.
struct SudokuPack {
    static let perLevel = 1_000
    static let levels = 10
    private let digits: [UInt8]

    init(data: Data) throws {
        let count = Self.levels * Self.perLevel
        guard (count * 82 - 1 ... count * 83).contains(data.count) else { throw SudokuFailure.pack }
        let bytes = Array(data)
        var result = [UInt8]()
        result.reserveCapacity(81 * count)
        var start = 0
        for line in 0..<count {
            let end = start + 81
            guard end <= bytes.count else { throw SudokuFailure.pack }
            for byte in bytes[start..<end] {
                guard (48...57).contains(byte) else { throw SudokuFailure.pack }
                result.append(byte - 48)
            }
            start = end
            if start == bytes.count && line == count - 1 { break }
            if start < bytes.count && bytes[start] == 13 { start += 1 }
            guard start < bytes.count, bytes[start] == 10 else { throw SudokuFailure.pack }
            start += 1
        }
        guard start == bytes.count else { throw SudokuFailure.pack }
        digits = result
    }

    fileprivate static func contains(level: Int, index: Int) -> Bool {
        (1...levels).contains(level) && (0..<perLevel).contains(index)
    }

    private func clues(level: Int, index: Int) -> [Int]? {
        guard Self.contains(level: level, index: index) else { return nil }
        let start = ((level - 1) * Self.perLevel + index) * 81
        return digits[start..<(start + 81)].map { Int($0) }
    }

    func puzzle(level: Int, index: Int) throws -> SudokuGame {
        guard let board = clues(level: level, index: index) else { throw SudokuFailure.pack }
        return try SudokuGame(level: level, index: index, givens: board)
    }

    /// A valid save might refer to a different edition of the puzzle collection.
    func validated(_ game: SudokuGame) -> Bool {
        guard let board = clues(level: game.level, index: game.index) else { return false }
        return game.givens == board
    }
}

private enum SudokuBoard {
    static let digits = 0x3FE // Bits 1 through 9.
    static func box(_ i: Int) -> Int { (i / 27) * 3 + (i % 9) / 3 }

    static let units: [[Int]] = {
        var groups = [[Int]](repeating: [], count: 27)
        for i in 0..<81 {
            groups[i / 9].append(i)
            groups[9 + i % 9].append(i)
            groups[18 + box(i)].append(i)
        }
        return groups
    }()

    static let peers: [[Int]] = (0..<81).map { cell in
        (0..<81).filter { other in
            cell != other && (cell / 9 == other / 9 || cell % 9 == other % 9 || box(cell) == box(other))
        }
    }

    /// Branch on the square with the fewest legal values. A second solution
    /// or an exhausted work budget invalidates the puzzle, including in saves.
    static func uniqueSolution(_ board: [Int]) -> [Int]? {
        guard board.count == 81 else { return nil }
        var cells = board
        var occupied = [Int](repeating: 0, count: 27)
        var empty = [Int]()
        for i in board.indices {
            let digit = board[i]
            if digit == 0 { empty.append(i); continue }
            guard (1...9).contains(digit) else { return nil }
            let bit = 1 << digit
            let row = i / 9, column = 9 + i % 9, block = 18 + box(i)
            guard (occupied[row] | occupied[column] | occupied[block]) & bit == 0 else { return nil }
            occupied[row] |= bit
            occupied[column] |= bit
            occupied[block] |= bit
        }
        guard !empty.isEmpty else { return nil }
        var answer: [Int]?
        var budget = 2_000_000

        func search(_ depth: Int) -> Bool {
            budget -= 1
            guard budget >= 0 else { return false }
            if depth == empty.count {
                guard answer == nil else { return false }
                answer = cells
                return true
            }
            var best = depth, mask = digits, size = 10
            for k in depth..<empty.count {
                let i = empty[k]
                let seen = occupied[i / 9] | occupied[9 + i % 9] | occupied[18 + box(i)]
                let options = digits & ~seen
                let count = options.nonzeroBitCount
                if count == 0 { return true }
                if count < size {
                    best = k
                    mask = options
                    size = count
                    if size == 1 { break }
                }
            }
            empty.swapAt(depth, best)
            let cell = empty[depth]
            let row = cell / 9, column = 9 + cell % 9, block = 18 + box(cell)
            while mask != 0 {
                let bit = mask & -mask
                mask ^= bit
                cells[cell] = bit.trailingZeroBitCount
                occupied[row] |= bit
                occupied[column] |= bit
                occupied[block] |= bit
                guard search(depth + 1) else { return false }
                occupied[row] ^= bit
                occupied[column] ^= bit
                occupied[block] ^= bit
            }
            cells[cell] = 0
            empty.swapAt(depth, best)
            return true
        }
        guard search(0) else { return nil }
        return answer
    }
}

struct SudokuGame: Codable {
    let level: Int
    let index: Int
    let givens: [Int]
    let solution: [Int]
    private(set) var cells: [Int]
    private(set) var notes = [Int](repeating: 0, count: 81)
    private(set) var hints = 0
    private(set) var mistakes = 0

    private struct Before: Codable {
        let cell: Int
        let digit: Int
        let marks: Int
    }
    private static let historyLimit = 128
    private var history: [[Before]] = []
    var canUndo: Bool { !history.isEmpty }
    var solved: Bool { cells == solution }

    fileprivate init(level: Int, index: Int, givens: [Int]) throws {
        guard SudokuPack.contains(level: level, index: index),
              let result = SudokuBoard.uniqueSolution(givens) else { throw SudokuFailure.board }
        self.level = level
        self.index = index
        self.givens = givens
        solution = result
        cells = givens
    }

    // Keep the solution out of the save. Decode only a solvable board and
    // check every delta before it can become an array index during undo.
    private enum CodingKeys: String, CodingKey {
        case level, index, givens, cells, notes, hints, mistakes, history
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(level: values.decode(Int.self, forKey: .level),
                      index: values.decode(Int.self, forKey: .index),
                      givens: values.decode([Int].self, forKey: .givens))
        cells = try values.decode([Int].self, forKey: .cells)
        notes = try values.decode([Int].self, forKey: .notes)
        hints = try values.decode(Int.self, forKey: .hints)
        mistakes = try values.decode(Int.self, forKey: .mistakes)
        history = try values.decode([[Before]].self, forKey: .history)
        guard cells.count == 81, notes.count == 81, hints >= 0, mistakes >= 0,
              history.count <= Self.historyLimit else { throw SudokuFailure.save }
        for i in cells.indices {
            guard givens[i] == 0 || givens[i] == cells[i],
                  Self.valid(cells[i], notes[i]) else { throw SudokuFailure.save }
        }
        for move in history {
            guard (1...21).contains(move.count) else { throw SudokuFailure.save }
            var seen = Set<Int>()
            for entry in move {
                guard cells.indices.contains(entry.cell), givens[entry.cell] == 0,
                      seen.insert(entry.cell).inserted, Self.valid(entry.digit, entry.marks)
                else { throw SudokuFailure.save }
            }
        }
    }

    private static func valid(_ digit: Int, _ marks: Int) -> Bool {
        (0...9).contains(digit) && marks & ~SudokuBoard.digits == 0 && (digit == 0 || marks == 0)
    }

    func isConflict(_ cell: Int) -> Bool {
        guard cells.indices.contains(cell), cells[cell] != 0 else { return false }
        return SudokuBoard.peers[cell].contains { cells[$0] == cells[cell] }
    }

    private func previous(_ cell: Int) -> Before {
        Before(cell: cell, digit: cells[cell], marks: notes[cell])
    }

    @discardableResult
    mutating func enter(_ digit: Int, at cell: Int, pencil: Bool) -> Bool {
        guard cells.indices.contains(cell), givens[cell] == 0,
              (0...9).contains(digit), !solved else { return false }
        var move = [previous(cell)]
        if pencil && digit != 0 {
            guard cells[cell] == 0 else { return false }
            notes[cell] ^= 1 << digit
        } else {
            guard cells[cell] != digit || notes[cell] != 0 else { return false }
            cells[cell] = digit
            notes[cell] = 0
            if digit != 0 {
                if digit != solution[cell] && mistakes < Int.max { mistakes += 1 }
                let bit = 1 << digit
                for other in SudokuBoard.peers[cell] where notes[other] & bit != 0 {
                    move.append(previous(other))
                    notes[other] &= ~bit
                }
            }
        }
        if history.count == Self.historyLimit { history.removeFirst() }
        history.append(move)
        return true
    }

    /// Prefer correcting a mistake, then naked singles, hidden singles, and
    /// finally an empty square with the fewest candidates left.
    private func nextHint() -> Int? {
        if let wrong = cells.indices.first(where: { cells[$0] != 0 && cells[$0] != solution[$0] }) {
            return wrong
        }
        var candidates = [Int](repeating: 0, count: 81)
        var best: Int?
        var minimum = 10
        for i in cells.indices where cells[i] == 0 {
            var mask = SudokuBoard.digits
            for peer in SudokuBoard.peers[i] { mask &= ~(1 << cells[peer]) }
            let count = mask.nonzeroBitCount
            if count == 1 { return i }
            candidates[i] = mask
            if count < minimum { minimum = count; best = i }
        }
        for unit in SudokuBoard.units {
            var seen = 0, repeated = 0
            for i in unit {
                repeated |= seen & candidates[i]
                seen |= candidates[i]
            }
            let unique = seen & ~repeated
            if unique != 0 { return unit.first { candidates[$0] & unique != 0 } }
        }
        return best
    }

    @discardableResult
    mutating func hint(at cell: Int?) -> Int? {
        guard !solved else { return nil }
        let target: Int? = cell.flatMap { i in
            cells.indices.contains(i) && cells[i] != solution[i] ? i : nil
        }
        guard let i = target ?? nextHint() else { return nil }
        let digit = solution[i]
        guard enter(digit, at: i, pencil: false) else { return nil }
        if hints < Int.max { hints += 1 }
        return i
    }

    mutating func undo() {
        guard let move = history.popLast() else { return }
        for entry in move {
            cells[entry.cell] = entry.digit
            notes[entry.cell] = entry.marks
        }
    }

    mutating func restart() {
        cells = givens
        notes = [Int](repeating: 0, count: 81)
        hints = 0
        mistakes = 0
        history.removeAll()
    }
}
