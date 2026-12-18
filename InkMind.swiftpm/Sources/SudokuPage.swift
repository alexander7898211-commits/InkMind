import SwiftUI

// A small index for the library. Each board has its own independent save so
// opening one puzzle never has to read all previously played games.
struct SudokuLog: Codable {
    var solved = Set<Int>()
    var open = [Int]()

    func next(in level:Int, after index:Int = -1) -> Int? {
        let start = (level-1)*1000
        let underway = Set(open)
        for offset in 1...1000 {
            let id = start + (index + offset) % 1000
            if !solved.contains(id), !underway.contains(id) { return id }
        }
        return open.first { $0/1000 == level-1 }
    }

    mutating func record(_ game:SudokuGame) -> Bool {
        let id = (game.level-1)*1000 + game.index
        if !game.solved, open.first == id { return false }
        open.removeAll { $0 == id }
        if game.solved { solved.insert(id) }
        else { open.insert(id,at:0) }
        return true
    }

    static var folder:URL { StudioDisk.folder("Sudoku") }
    static var file:URL { folder.appendingPathComponent("index.json") }
    static func board(_ id:Int) -> URL { folder.appendingPathComponent("\(id).json") }

    static func load() throws -> Self {
        guard FileManager.default.fileExists(atPath:file.path) else { return Self() }
        var log = try StudioDisk.load(Self.self,from:file)
        log.solved = log.solved.filter { (0..<10000).contains($0) }
        var seen = Set<Int>()
        log.open = log.open.filter { (0..<10000).contains($0) && seen.insert($0).inserted }
        return log
    }
}

private struct SudokuLevel: Identifiable {
    let id:Int
    static let names = ["Первые шаги","Разминка","Лёгкий","Умеренный","Средний",
                        "Продвинутый","Сложный","Эксперт","Мастер","Гроссмейстер"]
    var title:String { Self.names[id-1] }
}

struct SudokuStars: View {
    let level:Int
    var size:CGFloat = 14
    var body:some View {
        HStack(spacing:size * 0.21) {
            ForEach(1...10,id:\.self) { i in
                Image(systemName:i <= level ? "star.fill":"star")
                    .font(.system(size:size,weight:.medium))
                    .opacity(i <= level ? 1:0.36)
            }
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Сложность \(level) из 10")
    }
}

struct SudokuPage:View {
    @ObservedObject var journal:GameJournal
    let exit:()->Void
    @AppStorage("paper") private var paper = Paper.paper
    @State private var pack:SudokuPack?
    @State private var log = SudokuLog()
    @State private var game:SudokuGame?
    @State private var picker:SudokuLevel?
    @State private var help = false
    @State private var errorText:String?
    @State private var unavailable = false
    @State private var savingFailed = false

    var body:some View {
        ZStack {
            if let game {
                SudokuPlay(game:game,current:{ self.game },back:close,update:{ store($0) },
                           write:{ store($0,written:true) },next:nextGame)
                    .id((game.level-1)*1000+game.index)
            } else if unavailable {
                ContentUnavailableView {
                    Label("Судоку не открылись",systemImage:"square.grid.3x3")
                } description: {
                    Text("Не удалось прочитать набор задач или статистику.")
                } actions: {
                    Button("Повторить") { Task { await load() } }
                    Button("К играм",action:exit)
                }
            } else if pack == nil {
                ProgressView("Открываю судоку…")
            } else {
                library
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .buttonStyle(.plain)
        .printed(on:paper)
        .task { if pack == nil { await load() } }
        .sheet(item:$picker) { level in
            SudokuChooser(level:level,log:log) { id in
                picker = nil
                open(id)
            }
        }
        .sheet(isPresented:$help) { rules }
        .alert("Судоку",isPresented:Binding(get:{ errorText != nil },set:{ if !$0 { errorText=nil } })) {
            if savingFailed, let game {
                Button("Сохранить ещё раз") { store(game) }
            }
            Button("Закрыть",role:.cancel) {}
        } message:{ Text(errorText ?? "") }
    }

    private var library:some View {
        VStack(spacing:0) {
            HStack(spacing:16) {
                Button(action:exit) {
                    Image(systemName:"chevron.left").font(.title3).frame(width:44,height:44)
                }.accessibilityLabel("К играм")
                Text("Судоку").font(.system(size:33,weight:.bold,design:.serif))
                    .lineLimit(1).minimumScaleFactor(0.65).layoutPriority(1)
                Spacer()
                Text("Решено \(log.solved.count) из 10 000")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Button { help = true } label: {
                    Image(systemName:"questionmark.circle").font(.title2).frame(width:44,height:44)
                }.accessibilityLabel("Правила судоку")
            }.padding(.horizontal,24).padding(.vertical,12)
            Hairline()
            ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    if let id = log.open.first {
                        Button { open(id) } label: {
                            HStack(spacing:16) {
                                Image(systemName:"play.circle").font(.title)
                                VStack(alignment:.leading,spacing:6) {
                                    Text("Продолжить").font(.headline)
                                    Text("\(SudokuLevel(id:id/1000+1).title)  ·  № \(id%1000+1)")
                                        .font(.subheadline)
                                }
                                Spacer()
                                Image(systemName:"chevron.right")
                            }
                            .padding(18).foregroundStyle(paper.color)
                            .background(paper.print,in:RoundedRectangle(cornerRadius:InkMode.active ? 0:13))
                        }
                    }
                    Text("Сложность").font(.system(.title2,design:.serif).weight(.semibold))
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:254,maximum:440),spacing:18)],spacing:16) {
                        ForEach(1...10,id:\.self) { value in
                            levelCard(SudokuLevel(id:value))
                        }
                    }
                }.padding(24).frame(maxWidth:940)
            }.frame(maxWidth:.infinity)
        }
    }

    private func levelCard(_ level:SudokuLevel) -> some View {
        let count = log.solved.lazy.filter { $0/1000+1 == level.id }.count
        let shape = RoundedRectangle(cornerRadius:InkMode.active ? 0:12)
        return Button { picker = level } label: {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text(level.title).font(.system(size:21,weight:.semibold,design:.serif)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                    Image(systemName:count == 1000 ? "checkmark.seal":"chevron.right")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                SudokuStars(level:level.id)
                HStack(spacing:12) {
                    ProgressView(value:Double(count),total:1000).tint(paper.print)
                    Text("\(count) / 1 000").font(.footnote.monospacedDigit()).fixedSize()
                }.foregroundStyle(.secondary)
            }
            .padding(17).background(paper.print.opacity(0.028),in:shape)
            .overlay(shape.stroke(paper.print.opacity(0.24),lineWidth:0.8))
            .contentShape(Rectangle())
        }
    }

    private var rules:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    Text("Заполните поле цифрами от 1 до 9. В каждой строке, столбце и квадрате 3 × 3 каждая цифра должна встретиться только один раз.")
                        .font(.system(.title3,design:.serif))
                    Label("На 1–3 звёздах ищите клетки с одним вариантом. На 4–6 ищите также единственное место для цифры в строке, столбце или квадрате.",systemImage:"star")
                    Label("На 7–8 звёздах пригодятся блокировки и пары кандидатов. На 9–10 полезно разбирать несколько вариантов.",systemImage:"star.fill")
                    Label("Сначала выберите клетку, затем цифру. Исходные цифры менять нельзя.",systemImage:"hand.tap")
                    Label("Пишите Apple Pencil прямо в клетке. Сделайте короткую паузу после цифры или переходите к следующей клетке. Если появятся варианты, выберите нужную цифру. Распознавание работает без сети.",systemImage:"pencil.tip")
                    Label("Карандаш ставит пометки. Нажмите на цифру ещё раз, чтобы снять её.",systemImage:"pencil")
                    Label("Подсказка впишет одну верную цифру. Счётчики ошибок и подсказок сохраняются при отмене хода.",systemImage:"lightbulb")
                    Label("Можно начать несколько задач и возвращаться к любой из них. Результаты сохраняются на этом iPad.",systemImage:"bookmark")
                }.frame(maxWidth:.infinity,alignment:.leading).padding(26)
            }.navigationTitle("Как играть").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Готово") { help = false } } }
                .toolbarBackground(paper.color,for:.navigationBar).printed(on:paper)
        }.presentationDetents([.medium,.large])
    }

    private func load() async {
        unavailable = false
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource:"Sudoku",withExtension:"txt") else {
            unavailable = true
            return
        }
        do {
            let loaded = try await Task.detached(priority:.userInitiated) {
                (try SudokuPack(data:Data(contentsOf:url)),try SudokuLog.load())
            }.value
            guard !Task.isCancelled else { return }
            log = loaded.1
            pack = loaded.0
        } catch { unavailable = true }
    }

    private func open(_ id:Int) {
        guard let pack, (0..<10000).contains(id) else { return }
        let level = id/1000+1, index = id%1000
        let file = SudokuLog.board(id)
        do {
            if FileManager.default.fileExists(atPath:file.path) {
                let prior = try StudioDisk.load(SudokuGame.self,from:file)
                guard prior.level == level, prior.index == index, pack.validated(prior) else {
                    errorText = "Не удалось проверить сохранённую партию. Её файл оставлен без изменений."
                    return
                }
                store(prior)
            } else {
                store(try pack.puzzle(level:level,index:index))
            }
        } catch { errorText = "Задача не открылась. Попробуйте выбрать другой номер." }
    }

    private func close() {
        journal.playing(nil)
        game = nil
    }

    private func store(_ value:SudokuGame,written:Bool = false) {
        let prior = game
        game = value
        let id = (value.level-1)*1000 + value.index
        let edited = log.record(value)
        journal.sudoku(prior,value,log:log,written:written)
        do {
            try StudioDisk.save(value,to:SudokuLog.board(id))
            if edited || savingFailed { try StudioDisk.save(log,to:SudokuLog.file) }
            savingFailed = false
        } catch {
            savingFailed = true
            errorText = "Не удалось сохранить ход. Проверьте свободное место на iPad."
        }
    }

    private func nextGame() {
        guard let game else { return }
        if let id = log.next(in:game.level,after:game.index) { open(id) }
        else { close() }
    }
}

private struct SudokuChooser:View {
    let level:SudokuLevel
    let log:SudokuLog
    let select:(Int)->Void
    @AppStorage("paper") private var paper = Paper.paper
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private var start:Int { (level.id-1)*1000 }
    private var current:Int? { log.open.first { $0/1000 == level.id-1 } }
    private var fresh:Int? { log.next(in:level.id) }
    private var last:Int { page*50+50 }

    var body:some View {
        NavigationStack {
            VStack(spacing:15) {
                SudokuStars(level:level.id,size:16)
                HStack(spacing:10) {
                    if let current { choice("Продолжить",id:current,primary:true) }
                    if let fresh, fresh != current { choice("Новая задача",id:fresh,primary:current == nil) }
                }
                HStack {
                    Button { page -= 1 } label: {
                        Image(systemName:"chevron.left").frame(width:44,height:44).contentShape(Rectangle())
                    }.disabled(page == 0).accessibilityLabel("Предыдущие 50")
                    Spacer()
                    Menu {
                        ForEach(0..<20,id:\.self) { group in
                            Button("\(group*50+1) – \(group*50+50)") { page = group }
                        }
                    } label: {
                        HStack { Text("№ \(last-49) – \(last)").monospacedDigit(); Image(systemName:"chevron.down") }
                            .font(.headline).frame(minHeight:44)
                    }
                    Spacer()
                    Button { page += 1 } label: {
                        Image(systemName:"chevron.right").frame(width:44,height:44).contentShape(Rectangle())
                    }.disabled(page == 19).accessibilityLabel("Следующие 50")
                }
                ScrollView {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:58),spacing:8)],spacing:8) {
                        ForEach((start+last-50)..<(start+last),id:\.self) { id in
                            tile(id)
                        }
                    }.padding(2)
                }.id(page)
                HStack(spacing:24) {
                    Label("Начата",systemImage:"pencil")
                    Label("Решена",systemImage:"checkmark")
                }.font(.footnote).foregroundStyle(.secondary)
            }.padding(20).buttonStyle(.plain)
                .navigationTitle(level.title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Закрыть") { dismiss() } } }
                .toolbarBackground(paper.color,for:.navigationBar).printed(on:paper)
                .onAppear { if let id = current ?? fresh { page = (id % 1000)/50 } }
        }
    }

    private func choice(_ name:String,id:Int,primary:Bool) -> some View {
        Button { select(id) } label: {
            VStack(spacing:3) {
                Text(name).font(.subheadline.weight(.semibold))
                Text("№ \(id%1000+1)").font(.caption.monospacedDigit())
            }.padding(.vertical,10).frame(maxWidth:.infinity)
                .foregroundStyle(primary ? paper.color:paper.print)
                .background(primary ? paper.print:paper.print.opacity(0.075),in:RoundedRectangle(cornerRadius:InkMode.active ? 0:10))
        }
    }

    private func tile(_ id:Int) -> some View {
        let active = log.open.contains(id), solved = log.solved.contains(id)
        let shape = RoundedRectangle(cornerRadius:InkMode.active ? 0:7)
        return Button { select(id) } label: {
            VStack(spacing:3) {
                Text(String(id%1000+1)).font(.body.monospacedDigit().weight(active ? .bold:.regular))
                Image(systemName:active ? "pencil":"checkmark").font(.caption2.weight(.bold)).opacity(active || solved ? 1:0)
            }.frame(maxWidth:.infinity,minHeight:51)
                .foregroundStyle(active ? paper.color:paper.print)
                .background(active ? paper.print:paper.print.opacity(solved ? 0.13:0.035),in:shape)
                .overlay(shape.stroke(paper.print.opacity(0.18),lineWidth:0.7))
        }.accessibilityLabel("Задача \(id%1000+1), \(active ? "начата" : solved ? "решена":"новая")")
    }
}
