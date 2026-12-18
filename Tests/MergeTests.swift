import Foundation

@main
struct MergeTests {
    // Construct repeatable archived positions without giving the production
    // API a way to arbitrarily rewrite cells or a player's records.
    static func fixture(_ values:[Int]) throws -> MergeGame {
        let cells = values + [Int](repeating:0,count:16-values.count)
        let tiles = cells.filter { $0 != 0 }
        let count = tiles.reduce(0,+)/2
        let score = tiles.reduce(0) { $0 + $1 * ($1.trailingZeroBitCount-1) }
        let position:[String:Any] = ["cells":cells,"score":score,"seed":123,
                                     "moves":count-2,"merges":count-tiles.count]
        let bytes = try JSONSerialization.data(withJSONObject:["id":UUID().uuidString,"current":position])
        let game = try JSONDecoder().decode(MergeGame.self,from:bytes)
        precondition(game.isValid)
        return game
    }

    static func corrupted(_ game:MergeGame,_ key:String,_ field:String,_ value:Any) throws -> MergeGame {
        let bytes = try JSONEncoder().encode(game)
        var object = try JSONSerialization.jsonObject(with:bytes) as! [String:Any]
        var position = object[key] as! [String:Any]
        position[field] = value
        object[key] = position
        return try JSONDecoder().decode(MergeGame.self,from:JSONSerialization.data(withJSONObject:object))
    }

    static func main() throws {
        let start = MergeGame()
        precondition(start.isValid && start.moves == 0 && start.merges == 0 && !start.canUndo)
        precondition(start.highest == 2 && start.score == 0 && start.cells.filter { $0 != 0 } == [2,2])

        var line = try fixture([2,2,2,2])
        let paths = line.move(.left)
        precondition(paths.map(\.start) == [0,1,2,3] && paths.map(\.end) == [0,0,1,1])
        precondition(line.cells.prefix(2).elementsEqual([4,4]) && line.score == 8 && line.merges == 2)
        precondition(line.isValid && line.canUndo)
        let reply = line
        let restored = try JSONDecoder().decode(MergeGame.self,from:JSONEncoder().encode(reply))
        precondition(restored.isValid && restored.id == line.id)
        line = restored
        precondition(line.undo() && !line.undo() && line.score == 0 && !line.canUndo)
        line.move(.left)
        precondition(line.cells == reply.cells && line.score == reply.score && line.isValid)

        var gaps = try fixture([4,0,2,2])
        gaps.move(.right)
        precondition(gaps.cells[2] == 4 && gaps.cells[3] == 4 && gaps.score == 8 && gaps.isValid)
        var vertical = try fixture([2,0,0,0,2,0,0,0,2])
        vertical.move(.down)
        precondition(vertical.cells[12] == 4 && vertical.cells[8] == 2 && vertical.score == 4)
        precondition(vertical.undo())
        vertical.move(.up)
        precondition(vertical.cells[0] == 4 && vertical.cells[4] == 2 && vertical.score == 4)

        var noChange = try fixture([2,4,8])
        precondition(noChange.move(.left).isEmpty && !noChange.canUndo)
        var full = try fixture([2,4,2,4, 4,2,4,2, 2,4,2,4, 4,2,4,2])
        let old = full.cells
        precondition(full.finished)
        for d in MergeGame.Direction.allCases { precondition(full.move(d).isEmpty && full.cells == old) }
        var open = try fixture([2,4,2,4, 4,2,4,2, 2,4,2,4, 2,2,4,2])
        precondition(!open.finished && !open.move(.down).isEmpty && open.isValid)
        var win = try fixture([1024,1024,1024,1024])
        win.move(.left)
        precondition(win.highest == 2048 && !win.finished)
        win.move(.left)
        precondition(win.highest == 4096 && win.isValid)

        for invalid in [
            try corrupted(reply,"current","cells",[2,0]),
            try corrupted(reply,"current","score",44),
            try corrupted(reply,"current","merges",-1),
            try corrupted(reply,"current","moves",Int.max),
            try corrupted(reply,"previous","cells",[Int](repeating:3,count:16)),
            try corrupted(reply,"previous","seed",42)
        ] {
            precondition(!invalid.isValid)
        }

        // Every legal turn emits exactly one 2 or 4, and blocked turns
        // preserve the available undo as well as the board.
        for _ in 0..<12 {
            var game = MergeGame()
            for step in 0..<600 {
                guard !game.finished else { break }
                let old = game
                let directions = MergeGame.Direction.allCases
                for shift in directions.indices {
                    if !game.move(directions[(step+shift)%4]).isEmpty { break }
                    precondition(old.cells == game.cells && old.canUndo == game.canUndo && old.score == game.score)
                }
                let difference = game.cells.reduce(0,+) - old.cells.reduce(0,+)
                precondition(game.isValid && game.moves == old.moves+1 && [2,4].contains(difference))
                precondition(game.score >= old.score && game.merges >= old.merges)
                var undone = game
                precondition(undone.undo() && undone.cells == old.cells && undone.moves == old.moves)
            }
        }
        print("Merge tests passed")
    }
}
