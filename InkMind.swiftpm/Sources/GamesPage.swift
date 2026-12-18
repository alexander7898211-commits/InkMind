import SwiftUI

@MainActor
final class GameJournal:ObservableObject {
    enum Focus { case sudoku, merge }
    @Published private(set) var stats = GameStats()
    @Published private(set) var unreadable = false
    @Published var saveError = false
    @Published var notice:String?
    @Published private(set) var pending:Int?
    private let file = StudioDisk.folder("Games").appendingPathComponent("progress.json")
    private var focus:Focus?
    private var foreground = false
    private var started:TimeInterval?
    private var ready = false

    init() { load() }

    func load() {
        do {
            var value = GameStats()
            if FileManager.default.fileExists(atPath:file.path) {
                value = try StudioDisk.load(GameStats.self,from:file)
                guard value.isValid else { unreadable = true; return }
            }
            if let log = try? SudokuLog.load() {
                value.include(log.solved)
                pending = log.open.first
            }
            stats = value
            unreadable = false
            ready = true
        } catch { unreadable = true }
    }

    func save() {
        guard ready, !unreadable else { return }
        do { try StudioDisk.save(stats,to:file); saveError = false }
        catch { saveError = true }
    }

    // Only the active board counts. Menus and background time are excluded,
    // and no per-second timer needs to redraw the screen.
    private func settle() {
        if let started {
            let elapsed = max(0,ProcessInfo.processInfo.systemUptime-started)
            if focus == .sudoku { stats.sudokuSeconds += elapsed }
            if focus == .merge { stats.mergeSeconds += elapsed }
        }
        started = nil
    }

    func active(_ value:Bool) {
        guard foreground != value else { return }
        settle()
        foreground = value
        if !value && focus != nil { save() }
        if value && focus != nil { started = ProcessInfo.processInfo.systemUptime }
    }

    func playing(_ target:Focus?) {
        settle()
        focus = target
        if foreground && target != nil { started = ProcessInfo.processInfo.systemUptime }
        save()
    }

    private func celebrate(_ before:[GameBadge]) {
        let old = Set(before.filter(\.earned).map(\.id))
        let names = stats.badges.filter { $0.earned && !old.contains($0.id) }.map(\.name)
        if !names.isEmpty { notice = names.joined(separator:" · ") }
    }

    func sudoku(_ prior:SudokuGame?,_ value:SudokuGame,log:SudokuLog,written:Bool) {
        let before = stats.badges
        stats.record(from:prior,to:value,written:written)
        if value.solved { stats.include(log.solved) }
        pending = log.open.first
        if prior != nil { celebrate(before) }
        playing(value.solved ? nil:.sudoku)
    }

    func merge(_ value:MergeGame) {
        let before = stats.badges
        stats.record(value)
        celebrate(before)
        playing(value.finished ? nil:.merge)
    }
}

struct GamesPage:View {
    @AppStorage("paper") private var paper = Paper.paper
    @Environment(\.scenePhase) private var phase
    @StateObject private var journal = GameJournal()
    @State private var page:GameJournal.Focus?
    @State private var awards = false

    private var stats:GameStats { journal.stats }
    private var accent:Color { InkMode.active ? paper.print:Color(uiColor:InkColor.seal.printed(on:paper)) }
    private var card:RoundedRectangle { RoundedRectangle(cornerRadius:InkMode.active ? 0:14) }

    var body:some View {
        Group {
            if journal.unreadable {
                ContentUnavailableView {
                    Label("Сохранение игр недоступно",systemImage:"exclamationmark.triangle")
                } description:{
                    Text("Файл с рекордами и партией 2048 оставлен без изменений.")
                } actions:{ Button("Повторить") { journal.load() } }.printed(on:paper)
            } else {
                switch page {
                case .sudoku:
                    SudokuPage(journal:journal,exit:home)
                case .merge:
                    MergePlay(game:stats.board,bestScore:stats.bestScore,bestTile:stats.bestTile,
                              back:home,update:journal.merge)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .buttonStyle(.plain).printed(on:paper)
                case nil:
                    hub.printed(on:paper)
                }
            }
        }
        .onAppear { journal.active(phase == .active) }
        .onDisappear { journal.active(false) }
        .onChange(of:phase) { _,next in journal.active(next == .active) }
        .overlay(alignment:.top) {
            if let notice = journal.notice {
                Label(notice,systemImage:"trophy.fill").font(.headline)
                    .padding(.horizontal,18).padding(.vertical,12)
                    .foregroundStyle(paper.color).background(paper.print,in:card)
                    .padding(.top,66).allowsHitTesting(false)
                    .accessibilityLabel("Достижение. \(notice)")
                    .task(id:notice) {
                        try? await Task.sleep(for:.seconds(2.4))
                        if !Task.isCancelled { journal.notice = nil }
                    }
            }
        }
        .alert("Не удалось сохранить статистику и поле 2048",isPresented:$journal.saveError) {
            Button("Повторить") { journal.save() }
            Button("Закрыть",role:.cancel) {}
        } message:{ Text("Проверьте свободное место на iPad.") }
    }

    private func home() {
        journal.playing(nil)
        page = nil
    }

    private var hub:some View {
        GeometryReader { area in
            let columns = Array(repeating:GridItem(.flexible(),spacing:18),count:area.size.width >= 624 ? 2:1)
            ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    HStack {
                        Text("Игры").font(.system(size:36,weight:.bold,design:.serif))
                        Spacer()
                        Button { awards = true } label:{
                            Label("\(stats.badges.filter(\.earned).count) из \(stats.badges.count)",systemImage:"trophy")
                                .font(.subheadline.monospacedDigit()).frame(minHeight:44)
                        }.accessibilityLabel("Достижения. Открыто \(stats.badges.filter(\.earned).count) из \(stats.badges.count)")
                    }
                    LazyVGrid(columns:columns,spacing:16) {
                        cover(true)
                        cover(false)
                    }
                    Picker("Показать",selection:$awards) {
                        Text("Статистика").tag(false)
                        Text("Достижения").tag(true)
                    }.pickerStyle(.segmented)
                    if awards {
                        medals(true,columns:columns)
                        medals(false,columns:columns)
                    } else {
                        LazyVGrid(columns:columns,alignment:.leading,spacing:24) {
                            totals(true)
                            totals(false)
                        }
                        Text("Время идёт, пока игровое поле открыто на экране. Решённые задачи учитываются с первой версии судоку, остальные показатели собираются с этого обновления.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(area.size.width < 500 ? 16:28)
                .frame(maxWidth:1040).frame(maxWidth:.infinity)
            }.scrollBounceBehavior(.basedOnSize)
        }.buttonStyle(.plain)
    }

    private func cover(_ sudoku:Bool) -> some View {
        let title = sudoku ? "Судоку":"2048"
        let resume = sudoku ? journal.pending != nil:stats.board.moves > 0
        let caption = sudoku ? "10 уровней  ·  10 000 задач" : "Рекорд плитки  ·  " + (stats.bestTile == 0 ? "—":String(stats.bestTile))
        let action = !sudoku && stats.board.finished ? "Итоги партии" : resume ? (sudoku ? "К задачам":"Продолжить"):"Играть"
        return Button {
            if sudoku { page = .sudoku }
            else {
                page = .merge
                journal.playing(stats.board.finished ? nil:.merge)
            }
        } label:{
            VStack(spacing:16) {
                HStack(alignment:.center,spacing:10) {
                    VStack(alignment:.leading,spacing:8) {
                        Text(title).font(.system(size:32,weight:.bold,design:.serif))
                        Text(caption).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(2,reservesSpace:true)
                    }.minimumScaleFactor(0.75)
                    Spacer(minLength:0)
                    miniature(sudoku).accessibilityHidden(true)
                }
                Hairline()
                HStack {
                    Text(action).font(.headline)
                    Spacer()
                    Image(systemName:"arrow.right")
                }.foregroundStyle(accent)
            }
            .padding(18).background(paper.print.opacity(0.035),in:card)
            .overlay(card.stroke(paper.print.opacity(0.3),lineWidth:0.8))
            .contentShape(Rectangle())
        }
    }

    private func miniature(_ sudoku:Bool) -> some View {
        let size = sudoku ? 3:2
        let sample = sudoku ? [7,0,2,0,5,0,1,0,9]:[4,8,16,32]
        let step:CGFloat = sudoku ? 26:38
        return Grid(horizontalSpacing:sudoku ? 0:3,verticalSpacing:sudoku ? 0:3) {
            ForEach(0..<size,id:\.self) { row in
                GridRow {
                    ForEach(0..<size,id:\.self) { col in
                        let number = sample[row*size+col]
                        let dark = sudoku ? number == 5 : number == 32
                        Text(number == 0 ? " ":String(number))
                            .font(.system(size:sudoku ? 17:20,weight:.semibold,design:.serif))
                            .frame(width:step,height:step)
                            .foregroundStyle(dark ? paper.color:paper.print)
                            .background(dark ? accent:paper.print.opacity(sudoku ? 0.02:0.10))
                            .border(paper.print.opacity(0.30),width:0.55)
                    }
                }
            }
        }
    }

    private func totals(_ sudoku:Bool) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Text(sudoku ? "Судоку":"2048").font(.system(.title2,design:.serif).weight(.bold))
            Hairline()
            if sudoku {
                metric("Разных задач решено",String(stats.solved))
                metric("Высшая сложность",stats.hardest == 0 ? "—":"\(stats.hardest) ★")
                metric("Без подсказок",String(stats.unaided))
                metric("Без подсказок и ошибок",String(stats.flawless))
                metric("Цифр от руки",String(stats.written))
                metric("Подсказок",String(stats.hints))
                metric("Ошибок",String(stats.mistakes))
            } else {
                metric("Самая большая плитка",stats.bestTile == 0 ? "—":String(stats.bestTile))
                metric("Лучший счёт",String(stats.bestScore))
                metric("Начато партий",String(stats.plays))
                metric("Партий с 2048",String(stats.wins))
                metric("Ходов",String(stats.moves))
                metric("Слияний",String(stats.combinations))
                metric("Больше всего ходов за игру",String(stats.longest))
            }
            metric("Время в игре",duration(sudoku ? stats.sudokuSeconds:stats.mergeSeconds))
        }.padding(.horizontal,4)
    }

    private func duration(_ seconds:Double) -> String {
        let t = Int(seconds)
        if t < 60 { return "\(t) с" }
        if t < 3600 { return "\(t/60) мин \(t%60) с" }
        return "\(t/3600) ч \(t/60%60) мин"
    }

    private func metric(_ caption:String,_ value:String) -> some View {
        HStack(spacing:6) {
            Text(caption).font(.subheadline).foregroundStyle(.secondary).minimumScaleFactor(0.8)
            Spacer(minLength:2)
            Text(value).font(.headline.monospacedDigit()).fixedSize()
        }.accessibilityElement(children:.combine)
    }

    private func medals(_ sudoku:Bool,columns:[GridItem]) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Text(sudoku ? "Судоку":"2048").font(.system(.title2,design:.serif).weight(.bold))
            LazyVGrid(columns:columns,spacing:12) {
                ForEach(stats.badges.filter { $0.sudoku == sudoku }) { badge in
                    HStack(spacing:12) {
                        Image(systemName:badge.icon).font(.title2).frame(width:44,height:44)
                            .foregroundStyle(badge.earned ? paper.color:paper.print.opacity(0.6))
                            .background(badge.earned ? accent:paper.print.opacity(0.08),in:Circle())
                        VStack(alignment:.leading,spacing:5) {
                            Text(badge.name).font(.headline)
                            Text(badge.detail).font(.caption).foregroundStyle(.secondary)
                            if !badge.earned {
                                ProgressView(value:Double(badge.value),total:Double(badge.target)).tint(accent)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        Image(systemName:badge.earned ? "checkmark.seal.fill":"lock")
                            .foregroundStyle(badge.earned ? accent:paper.print.opacity(0.5))
                    }
                    .padding(14).frame(minHeight:92)
                    .overlay(card.stroke(paper.print.opacity(0.24),lineWidth:0.7))
                    .accessibilityElement(children:.combine)
                    .accessibilityValue(badge.earned ? "Получено":"\(badge.value) из \(badge.target)")
                }
            }
        }
    }
}
