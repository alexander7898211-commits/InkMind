import Foundation

// Compile with MenuEdge.swift, GameStats.swift, MergeCore.swift and SudokuCore.swift.
@main
struct GameStatsTests {
    static func main() throws {
        precondition(CommandLine.arguments.count == 2)
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let pack = try SudokuPack(data: Data(contentsOf: url))
        checkDivider()
        var stats = GameStats()
        precondition(!stats.badges.isEmpty && !stats.badges.contains { $0.earned })
        precondition(Set(stats.badges.map(\.id)).count == stats.badges.count)
        try checkMerge(&stats)
        try checkSudoku(pack, &stats)
        let saved = try restore(stats)
        let earned = Set(saved.badges.filter { $0.earned }.map(\.id))
        precondition(earned.isSuperset(of: ["m.first", "m.win", "s.first", "s.clean", "s.master"]))
        precondition(!earned.contains("m.double") && !earned.contains("s.pen"))
        var damaged = saved
        damaged.moves = saved.board.moves - 1
        precondition(!damaged.isValid)
        damaged = saved
        damaged.wins = saved.plays + 1
        precondition(!damaged.isValid)
        print("Game statistics tests passed")
    }

    static func checkDivider() {
        for screen in [CGSize(width:810,height:1080), CGSize(width:1080,height:810),
                       CGSize(width:640,height:480)] {
            // Moving a window changes the global frame, not the local layout.
            for origin in [CGFloat(-20),0,24,32,44,60,180] {
                for inset in [CGFloat(0),20,24,32,44,54,64] {
                    let edge = MenuEdge(inset:inset)
                    let barBottom = origin + inset
                    precondition(origin + edge.start >= barBottom + 18)
                    precondition(edge.start < screen.height - 12)
                    if inset == 0 { precondition(edge.start == 32) }
                }
            }
        }
        print("Sidebar clearance verified in portrait, landscape and windowed layouts")
    }

    static func counters(_ stats: GameStats) -> [Int] {
        [stats.plays, stats.moves, stats.combinations, stats.bestScore, stats.bestTile,
         stats.wins, stats.solved, stats.flawless, stats.written, stats.hints,
         stats.mistakes, stats.hardest, stats.longest, stats.completed, stats.unaided]
    }

    static func restore(_ stats: GameStats) throws -> GameStats {
        let data = try JSONEncoder().encode(stats)
        let saved = try JSONDecoder().decode(GameStats.self, from: data)
        precondition(saved.isValid && counters(saved) == counters(stats))
        precondition(saved.board.isValid && saved.board.id == stats.board.id)
        precondition(saved.board.cells == stats.board.cells && saved.board.canUndo == stats.board.canUndo)
        precondition(saved.badges.map(\.id) == stats.badges.map(\.id))
        precondition(saved.badges.map(\.earned) == stats.badges.map(\.earned))
        return saved
    }

    // Two equal tiles on the first row. Assume every spawn so far was a 2.
    static func pair(_ tile: Int, id: UUID = UUID()) throws -> MergeGame {
        let cells = [tile, tile] + [Int](repeating: 0, count: 14)
        let position: [String: Any] = [
            "cells": cells, "moves": tile - 2, "merges": tile - 2, "seed": 123,
            "score": 2 * tile * (tile.trailingZeroBitCount - 1)
        ]
        let data = try JSONSerialization.data(withJSONObject: ["id": id.uuidString, "current": position])
        let board = try JSONDecoder().decode(MergeGame.self, from: data)
        precondition(board.isValid)
        return board
    }

    static func checkMerge(_ stats: inout GameStats) throws {
        var board = try pair(2)
        stats.record(board)
        precondition(stats.plays == 0 && stats.moves == 0 && stats.combinations == 0)
        precondition(!board.move(.left).isEmpty)
        stats.record(board)
        stats.record(board)
        precondition(stats.plays == 1 && stats.moves == 1 && stats.combinations == 1)
        precondition(stats.bestTile == 4 && stats.bestScore == 4 && stats.wins == 0)

        stats = try restore(stats)
        board = stats.board
        precondition(board.undo())
        stats.record(board)
        precondition(stats.plays == 1 && stats.moves == 0 && stats.combinations == 0)
        precondition(stats.bestTile == 4 && stats.bestScore == 4 && stats.longest == 1)
        precondition(stats.badges.contains { $0.id == "m.first" && $0.earned })
        // Even a relaunch at zero moves must not count this UUID twice.
        stats = try restore(stats)
        board.move(.right)
        stats.record(board)
        precondition(stats.plays == 1 && stats.moves == 1 && stats.combinations == 1)
        board = try pair(2)
        stats.record(board)
        precondition(stats.plays == 1 && stats.moves == 1 && stats.combinations == 1)
        board.move(.left)
        stats.record(board)
        precondition(stats.plays == 2 && stats.moves == 2 && stats.combinations == 2)

        // Fast-forward the second game to just before its winning move.
        board = try pair(1024, id: board.id)
        stats.record(board)
        board.move(.left)
        stats.record(board)
        precondition(stats.wins == 1 && stats.bestTile == 2048 && stats.bestScore == board.score)
        let record = board.score
        precondition(board.undo())
        stats.record(board)
        precondition(stats.bestTile == 2048 && stats.bestScore == record)
        stats = try restore(stats)
        board.move(.right)
        stats.record(board)
        precondition(stats.wins == 1 && stats.plays == 2 && stats.longest == board.moves)
        precondition(stats.moves == board.moves + 1 && stats.combinations == board.merges + 1)
    }

    static func checkSudoku(_ pack: SudokuPack, _ stats: inout GameStats) throws {
        let previous = counters(stats)
        var game = try pack.puzzle(level: 3, index: 0)
        let i = game.cells.firstIndex(of: 0)!
        let correct = game.solution[i]
        stats.record(from: nil, to: game, written: false)
        var before = game
        precondition(game.enter(correct, at: i, pencil: true))
        stats.record(from: before, to: game, written: true)
        precondition(stats.written == 1 && stats.mistakes == 0)
        before = game
        precondition(game.enter(correct % 9 + 1, at: i, pencil: false))
        stats.record(from: before, to: game, written: false)
        before = game
        precondition(game.hint(at: i) == i)
        stats.record(from: before, to: game, written: false)
        precondition(stats.mistakes == 1 && stats.hints == 1 && stats.written == 1)
        finish(&game, &stats)
        stats.include([2000])
        precondition(stats.solved == 1 && stats.flawless == 0 && stats.hardest == 3)
        precondition(stats.completed == 1 && stats.unaided == 0)

        before = game
        game.restart()
        stats.record(from: before, to: game, written: false)
        precondition(stats.mistakes == 1 && stats.hints == 1)
        before = game
        precondition(game.enter(correct, at: i, pencil: false))
        stats.record(from: before, to: game, written: true)
        finish(&game, &stats)
        stats.record(from: game, to: game, written: false)
        stats.include([2000])
        precondition(stats.written == 2 && stats.flawless == 1 && stats.solved == 1)
        precondition(stats.completed == 2 && stats.unaided == 1)
        precondition(stats.hints == 1 && stats.mistakes == 1)
        // Existing Sudoku logs carry puzzle IDs, but no proof of flawless runs.
        stats.include([0, 2000, 9999])
        stats.include([0, 2000, 9999])
        precondition(stats.solved == 3 && stats.hardest == 10 && stats.flawless == 1)
        precondition(counters(stats).prefix(6).elementsEqual(previous.prefix(6)))
    }

    static func finish(_ game: inout SudokuGame, _ stats: inout GameStats) {
        for i in game.cells.indices where game.cells[i] == 0 {
            let before = game
            let digit = game.solution[i]
            precondition(game.enter(digit, at: i, pencil: false))
            stats.record(from: before, to: game, written: false)
        }
        precondition(game.solved)
    }
}
