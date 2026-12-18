import Foundation

// Build with SudokuCore.swift only. Pass the bundled Sudoku.txt as argv[1].
@main
struct SudokuTests {
    static let puzzle = "530070000600195000098000060800060003400803001700020006060000280000419005000080079"
    static let solved = "534678912672195348198342567859761423426853791713924856961537284287419635345286179"

    static func main() throws {
        precondition(CommandLine.arguments.count == 2)
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let pack = try SudokuPack(data: data)
        try checkCollection(pack)
        try checkErrors(data)
        let fixture = try replacingFirst(data, with: puzzle)
        try checkMoves(fixture)
        try checkSaves(fixture)
        print("Sudoku tests passed: 10000 distinct puzzles, one solution each, moves, notes, undo, hints and saves")
    }

    static func replacingFirst(_ data: Data, with text: String) throws -> SudokuPack {
        var bytes = data
        bytes.replaceSubrange(0..<81, with: text.utf8)
        return try SudokuPack(data: bytes)
    }

    static func checkCollection(_ pack: SudokuPack) throws {
        let start = ProcessInfo.processInfo.systemUptime
        var seen = Set<Data>()
        let full = Set(1...9)
        for level in 1...10 {
            var total = 0
            for index in 0..<1_000 {
                // Construction independently searches for a second solution.
                let game = try pack.puzzle(level: level, index: index)
                precondition(game.level == level && game.index == index && pack.validated(game))
                precondition(game.cells == game.givens && !game.solved)
                precondition(seen.insert(Data(game.givens.map { UInt8($0) })).inserted)
                let result = game.solution
                for i in game.givens.indices where game.givens[i] != 0 {
                    precondition(result[i] == game.givens[i])
                    total += 1
                }
                for group in 0..<9 {
                    let origin = 27 * (group / 3) + 3 * (group % 3)
                    var row = Set<Int>(), column = Set<Int>(), block = Set<Int>()
                    for j in 0..<9 {
                        row.insert(result[group * 9 + j])
                        column.insert(result[j * 9 + group])
                        block.insert(result[origin + 9 * (j / 3) + (j % 3)])
                    }
                    precondition(row == full && column == full && block == full)
                }
            }
            print("Sudoku level", level, "1000 boards, average clues", Double(total) / 1000)
        }
        precondition(seen.count == 10_000)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("Sudoku whole-pack verification seconds", elapsed)
    }

    static func checkErrors(_ data: Data) throws {
        precondition((try? SudokuPack(data: Data())) == nil)
        precondition((try? SudokuPack(data: Data(data.dropLast(82)))) == nil)
        var bad = data
        bad[45] = 65
        precondition((try? SudokuPack(data: bad)) == nil)
        bad = data
        bad[81] = 48
        precondition((try? SudokuPack(data: bad)) == nil)
        let crlf = String(decoding: data, as: UTF8.self)
            .split(whereSeparator: { $0.isNewline }).joined(separator: "\r\n")
        let pack = try SudokuPack(data: Data(crlf.utf8))
        for (level, index) in [(0, 0), (11, 0), (1, -1), (10, 1000), (Int.min, Int.max)] {
            precondition((try? pack.puzzle(level: level, index: index)) == nil)
        }
        let broken = [
            String(repeating: "0", count: 81), // many solutions
            "55" + String(puzzle.dropFirst(2)), // duplicate clue
            "531" + String(puzzle.dropFirst(3)), // no duplicate, no solution
            solved // no empty cell
        ]
        for board in broken {
            let malformed = try replacingFirst(data, with: board)
            precondition((try? malformed.puzzle(level: 1, index: 0)) == nil)
        }
    }

    static func checkMoves(_ pack: SudokuPack) throws {
        var game = try pack.puzzle(level: 1, index: 0)
        let expected = solved.utf8.map { Int($0) - 48 }
        precondition(game.solution == expected)
        precondition(!game.canUndo && !game.solved)
        precondition(!game.enter(0, at: 0, pencil: false))
        precondition(!game.enter(6, at: 0, pencil: true))
        precondition(!game.enter(10, at: 2, pencil: true))
        precondition(!game.enter(-1, at: 2, pencil: false))
        precondition(!game.enter(3, at: Int.max, pencil: true))
        precondition(!game.isConflict(Int.min) && !game.canUndo)
        for i in [2, 3, 10, 11, 70] {
            precondition(game.enter(4, at: i, pencil: true))
        }
        precondition(game.enter(2, at: 3, pencil: true))
        let pencilled = game.notes
        precondition(pencilled[3] == ((1 << 2) | (1 << 4)))
        precondition(game.enter(4, at: 2, pencil: false))
        precondition(game.notes[2] == 0 && game.notes[10] == 0 && game.notes[11] == 0)
        precondition(game.notes[3] == 1 << 2 && game.notes[70] == 1 << 4)
        precondition(!game.enter(2, at: 2, pencil: true))
        game.undo()
        precondition(game.notes == pencilled && game.cells == game.givens)
        precondition(game.enter(0, at: 3, pencil: true) && game.notes[3] == 0)
        precondition(game.enter(5, at: 2, pencil: false))
        precondition(game.isConflict(0) && game.isConflict(2) && game.mistakes == 1)
        precondition(!game.enter(5, at: 2, pencil: false) && game.mistakes == 1)
        precondition(game.hint(at: nil) == 2 && game.hints == 1 && game.cells[2] == 4)
        precondition(!game.isConflict(0) && !game.isConflict(2))
        game.undo()
        precondition(game.isConflict(2) && game.hints == 1 && game.mistakes == 1)
        game.restart()
        precondition(!game.canUndo && game.hints == 0 && game.mistakes == 0)
        precondition(game.notes.allSatisfy { $0 == 0 } && game.cells == game.givens)
        precondition(game.hint(at: 3) == 3 && game.cells[3] == expected[3])
        precondition(game.hint(at: nil) != nil)
        for cell in expected.indices where game.cells[cell] == 0 {
            precondition(game.enter(expected[cell], at: cell, pencil: false))
        }
        precondition(game.solved && game.hint(at: nil) == nil)
        game.undo()
        precondition(!game.solved)
        game.restart()
        for _ in 0..<300 { precondition(game.enter(4, at: 2, pencil: true)) }
        precondition(game.notes[2] == 0)
        var depth = 0
        while game.canUndo { game.undo(); depth += 1 }
        precondition(depth == 128 && game.notes[2] == 0)
    }

    static func checkSaves(_ pack: SudokuPack) throws {
        var game = try pack.puzzle(level: 1, index: 0)
        game.enter(4, at: 3, pencil: true)
        game.enter(2, at: 3, pencil: true)
        game.hint(at: 2)
        let data = try JSONEncoder().encode(game)
        var loaded = try JSONDecoder().decode(SudokuGame.self, from: data)
        precondition(pack.validated(loaded) && loaded.cells == game.cells && loaded.notes == game.notes)
        precondition(loaded.hints == 1 && loaded.canUndo)
        loaded.undo()
        precondition(loaded.cells == loaded.givens && loaded.notes[3] == ((1 << 4) | (1 << 2)))
        let original = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(original["solution"] == nil)
        func decode(_ key: String, _ replacement: Any) throws -> SudokuGame {
            var changed = original
            changed[key] = replacement
            let bytes = try JSONSerialization.data(withJSONObject: changed)
            return try JSONDecoder().decode(SudokuGame.self, from: bytes)
        }
        let injected = try decode("solution", [1])
        precondition(injected.solution == game.solution)
        let different = try decode("index", 1)
        precondition(!pack.validated(different))
        var changed = game.cells
        changed[0] = 0
        precondition((try? decode("cells", changed)) == nil)
        precondition((try? decode("cells", [0])) == nil)
        precondition((try? decode("notes", [Int](repeating: 1024, count: 81))) == nil)
        precondition((try? decode("level", 0)) == nil)
        precondition((try? decode("hints", -1)) == nil)
        for cell in [-1, 0, 81] {
            let move = [["cell": cell, "digit": 0, "marks": 0]]
            precondition((try? decode("history", [move])) == nil)
        }
    }
}
