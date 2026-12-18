import Foundation

struct GameBadge: Identifiable {
    let id: String
    let icon: String
    let name: String
    let detail: String
    let value: Int
    let target: Int
    var earned: Bool { value >= target }
    var sudoku: Bool { id.hasPrefix("s.") }

    init(_ id:String, _ icon:String, _ name:String, _ detail:String, _ value:Int, _ target:Int) {
        self.id = id
        self.icon = icon
        self.name = name
        self.detail = detail
        self.value = value
        self.target = target
    }
}

// One snapshot keeps the current board and the records it generated in sync.
struct GameStats: Codable {
    var board = MergeGame()
    var plays = 0
    var moves = 0
    var combinations = 0
    var bestScore = 0
    var bestTile = 0
    var wins = 0
    var longest = 0
    private var madePair = false
    private var counted = false
    private var reachedGoal = false

    var solved = 0
    var hardest = 0
    var flawless = 0
    var written = 0
    var hints = 0
    var mistakes = 0
    var completed = 0
    var unaided = 0
    var sudokuSeconds = 0.0
    var mergeSeconds = 0.0

    // The existing 0.5.16 index is authoritative for unique solved boards.
    mutating func include(_ solvedIDs:Set<Int>) {
        solved = solvedIDs.count
        hardest = solvedIDs.max().map { $0/1000+1 } ?? 0
    }

    mutating func record(from prior:SudokuGame?,to game:SudokuGame,written byPen:Bool) {
        guard let prior, prior.level == game.level, prior.index == game.index, !prior.solved else { return }
        if byPen { written += 1 }
        hints += max(0,game.hints-prior.hints)
        mistakes += max(0,game.mistakes-prior.mistakes)
        if game.solved {
            completed += 1
            if game.hints == 0 {
                unaided += 1
                if game.mistakes == 0 { flawless += 1 }
            }
        }
    }

    mutating func record(_ new:MergeGame) {
        if new.id != board.id {
            moves += new.moves
            combinations += new.merges
            counted = false
            reachedGoal = false
        } else {
            // Undo rolls back the move and its combinations. Earned records stand.
            moves += new.moves - board.moves
            combinations += new.merges - board.merges
        }
        board = new
        guard new.moves > 0 else { return }
        if !counted { plays += 1; counted = true }
        if !reachedGoal && new.highest >= 2048 { wins += 1; reachedGoal = true }
        if new.merges > 0 { madePair = true }
        bestTile = max(bestTile,new.highest)
        bestScore = max(bestScore,new.score)
        longest = max(longest,new.moves)
    }

    var isValid:Bool {
        let totals = [plays,moves,combinations,bestScore,bestTile,wins,longest,solved,
                      hardest,flawless,written,hints,mistakes,completed,unaided]
        return board.isValid && totals.allSatisfy { (0...Int.max/4).contains($0) }
            && moves >= board.moves && combinations >= board.merges
            && wins <= plays && bestTile <= 16_777_216 && hardest <= 10 && solved <= 10000
            && (0...1e11).contains(sudokuSeconds) && (0...1e11).contains(mergeSeconds)
    }

    var badges:[GameBadge] {
        [
            GameBadge("s.first","square.grid.3x3","Всё на месте","Решить первое судоку",solved,1),
            GameBadge("s.clean","checkmark.seal","Чистовик","Решить без ошибок и подсказок",flawless,1),
            GameBadge("s.pen","pencil.tip","Каллиграф","Вписать 50 цифр пером",written,50),
            GameBadge("s.stack","books.vertical","Тетрадь задач","Решить 25 разных судоку",solved,25),
            GameBadge("s.master","crown","Гроссмейстер","Решить задачу на 10 звёзд",hardest,10),
            GameBadge("m.first","square.on.square","Первая пара","Объединить две плитки",madePair ? 1:0,1),
            GameBadge("m.128","square.stack.3d.up","Стопка листов","Собрать число 128",bestTile,128),
            GameBadge("m.512","book.closed","Толстый том","Собрать число 512",bestTile,512),
            GameBadge("m.score","star","Пять знаков","Набрать 10 000 очков за партию",bestScore,10000),
            GameBadge("m.win","trophy","Первое издание","Собрать число 2048",bestTile,2048),
            GameBadge("m.double","sparkles","Второй тираж","Собрать число 4096",bestTile,4096)
        ]
    }
}
