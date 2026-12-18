import SwiftUI

struct SudokuPlay:View {
    let game:SudokuGame
    let current:()->SudokuGame?
    let back:()->Void
    let update:(SudokuGame)->Void
    let write:(SudokuGame)->Void
    let next:()->Void

    private static let digits:SudokuDigits? = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource:"SudokuDigits",withExtension:"bin"),
              let data = try? Data(contentsOf:url) else { return nil }
        return try? SudokuDigits(data:data)
    }()
    @AppStorage("sudoku.handwriting") private var handwriting = true
    @State private var choices:[Int]?
    @State private var pendingCell:Int?

    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("sudoku.check") private var check = true
    @State private var selected:Int?
    @State private var pencil = false
    @State private var restarting = false

    private var editable:Bool {
        guard let selected else { return false }
        return !game.solved && game.givens[selected] == 0
    }

    var body:some View {
        VStack(spacing:0) {
            header
            Hairline()
            GeometryReader { area in
                let wide = area.size.width >= 730 && area.size.width > area.size.height
                if wide {
                    let side = min(780,max(320,min(area.size.width-328,area.size.height-52)))
                    HStack(spacing:30) {
                        board(side)
                        ScrollView {
                            controls(wide:true).frame(width:246)
                                .frame(minHeight:area.size.height)
                        }.frame(width:246).scrollBounceBehavior(.basedOnSize)
                    }.frame(width:area.size.width,height:area.size.height)
                } else {
                    let side = max(220,min(760,min(area.size.width-36,max(350,area.size.height-252))))
                    ScrollView {
                        VStack(spacing:18) {
                            board(side)
                            controls(wide:false,narrow:side < 444).frame(width:side)
                        }
                        .padding(.vertical,18)
                        .frame(maxWidth:.infinity,minHeight:area.size.height)
                    }.scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .onAppear { selected = game.cells.firstIndex(of:0) }
        .onChange(of:selected) { _,cell in
            if pendingCell != cell { dismissChoices() }
        }
        .onChange(of:handwriting) { _,_ in dismissChoices() }
        .confirmationDialog("Начать эту задачу заново?",isPresented:$restarting,titleVisibility:.visible) {
            Button("Начать заново",role:.destructive) {
                dismissChoices()
                guard var copy = latest else { return }
                copy.restart()
                pencil = false
                selected = copy.cells.firstIndex(of:0)
                update(copy)
            }
            Button("Отмена",role:.cancel) {}
        } message:{ Text("Цифры и пометки текущей партии будут сброшены. Остальные партии сохранятся.") }
    }

    private var header:some View {
        HStack(spacing:12) {
            Button(action:back) {
                HStack(spacing:6) {
                    Image(systemName:"chevron.left")
                    ViewThatFits(in:.horizontal) {
                        Text("Судоку").font(.headline).fixedSize()
                        EmptyView()
                    }
                }.frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }.accessibilityLabel("К выбору сложности")
            Spacer(minLength:0)
            VStack(spacing:5) {
                Text("Задача № \(game.index+1)").font(.system(.title3,design:.serif).weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.65)
                SudokuStars(level:game.level,size:11)
            }
            Spacer(minLength:0)
            Menu {
                if Self.digits != nil {
                    Toggle("Писать Apple Pencil",isOn:$handwriting)
                } else {
                    Text("Ввод пером недоступен. Используйте кнопки с цифрами.")
                }
                Toggle("Показывать ошибки",isOn:$check)
                Button("Начать заново",systemImage:"arrow.counterclockwise",role:.destructive) { restarting = true }
            } label: {
                Image(systemName:"ellipsis.circle").font(.title2).frame(width:44,height:44)
            }.accessibilityLabel("Настройки партии")
        }.padding(.horizontal,16).padding(.vertical,10)
    }

    private func board(_ side:CGFloat) -> some View {
        SudokuGrid(game:game,paper:paper,side:side,check:check,selected:$selected)
            .frame(width:side,height:side)
            .overlay {
                SudokuPencil(enabled:handwriting && Self.digits != nil && !game.solved && !restarting,
                             ink:UIColor(paper.print),begin:{ cell in
                    dismissChoices()
                    selected = cell
                },finished:recognize)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }

    // Pencil's last stroke may finish on the next tap. Read the live board
    // instead of an older view snapshot, and ignore events after navigation.
    private var latest:SudokuGame? {
        guard let now = current(), now.level == game.level, now.index == game.index else { return nil }
        return now
    }

    private func dismissChoices() {
        pendingCell = nil
        choices = nil
    }

    private func recognize(_ cell:Int,_ strokes:[[CGPoint]]) {
        guard handwriting, let now = latest, !now.solved, now.givens[cell] == 0,
              !pencil || now.cells[cell] == 0, let model = Self.digits else { return }
        let guesses = model.classify(strokes)
        selected = cell
        if let best = guesses.first, best.score >= 0.72 {
            accept(best.digit,at:cell)
        } else {
            pendingCell = cell
            choices = guesses.map { $0.digit }
        }
    }

    private func accept(_ digit:Int,at cell:Int) {
        dismissChoices()
        guard var copy = latest, copy.enter(digit,at:cell,pencil:pencil) else { return }
        write(copy)
    }

    private func suggestions(_ digits:[Int],at cell:Int) -> some View {
        HStack(spacing:4) {
            Text(digits.isEmpty ? "Напишите ещё раз":"Какая цифра?")
                .font(.caption.weight(.medium)).minimumScaleFactor(0.75)
            ForEach(digits,id:\.self) { digit in
                Button { accept(digit,at:cell) } label:{
                    Text(String(digit)).font(.title3.bold())
                        .frame(maxWidth:44,minHeight:44)
                        .background(paper.print.opacity(0.09),in:RoundedRectangle(cornerRadius:6))
                }.accessibilityLabel("Вписать \(digit)")
            }
            Button { dismissChoices() } label:{
                Image(systemName:"xmark").frame(width:34,height:44)
            }.accessibilityLabel("Отменить ввод")
        }
    }

    @ViewBuilder private func controls(wide:Bool,narrow:Bool=false) -> some View {
        if game.solved {
            VStack(spacing:14) {
                Label("Судоку решено",systemImage:"checkmark.seal")
                    .font(.system(.title2,design:.serif).weight(.semibold))
                Text("Ошибок — \(game.mistakes)   ·   Подсказок — \(game.hints)")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Button(action:next) {
                    Text("Следующая задача").font(.headline)
                        .frame(maxWidth:.infinity,minHeight:48).foregroundStyle(paper.color)
                        .background(paper.print,in:RoundedRectangle(cornerRadius:InkMode.active ? 0:10))
                }
                Button("К уровням",action:back).frame(minHeight:44)
            }
        } else {
            VStack(spacing:wide ? 18:12) {
                if let choices,let pendingCell {
                    suggestions(choices,at:pendingCell)
                } else { counters }
                keypad(columns:wide || narrow ? 3:9)
                actions(wide:wide || narrow)
            }
        }
    }

    private var counters:some View {
        HStack(spacing:6) {
            let blank = game.cells.filter { $0 == 0 }.count
            metric("Пустых",value:blank)
            if check { metric("Ошибок",value:game.mistakes) }
            metric("Подсказок",value:game.hints)
        }
    }

    private func metric(_ caption:String,value:Int) -> some View {
        VStack(spacing:3) {
            Text(String(value)).font(.system(.headline,design:.rounded).monospacedDigit())
            Text(caption).font(.caption).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity)
    }

    private func keypad(columns:Int) -> some View {
        let grid = Array(repeating:GridItem(.flexible(),spacing:6),count:columns)
        return LazyVGrid(columns:grid,spacing:7) {
            ForEach(1...9,id:\.self) { digit in
                key(digit,compact:columns == 9)
            }
        }
    }

    private func key(_ digit:Int,compact:Bool) -> some View {
        let count = game.cells.filter { $0 == digit }.count
        let used = count == 9 && !game.cells.indices.contains { game.cells[$0] == digit && game.isConflict($0) }
        let shape = RoundedRectangle(cornerRadius:InkMode.active ? 0:10)
        let marked = selected.map { game.notes[$0] & (1 << digit) != 0 } ?? false
        let active = pencil && marked
        return Button { enter(digit) } label: {
            ZStack {
                Text(String(digit)).font(.system(size:pencil ? 22:29,weight:pencil ? .regular:.medium,design:.rounded))
                    .opacity(used && !marked ? 0.4:1)
                if used {
                    Image(systemName:"checkmark").font(.system(size:9,weight:.bold))
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing).padding(5)
                }
            }
            .frame(maxWidth:.infinity).frame(height:compact ? 53:62)
            .foregroundStyle(active ? paper.color:paper.print)
            .background(active ? paper.print:paper.print.opacity(0.055),in:shape)
            .overlay(shape.stroke(paper.print.opacity(0.23),lineWidth:0.65))
            .contentShape(Rectangle())
        }
        .disabled(!editable)
        .accessibilityLabel("\(pencil ? "Пометка":"Цифра") \(digit)")
        .keyboardShortcut(KeyEquivalent(Character(String(digit))),modifiers:[])
    }

    private func actions(wide:Bool) -> some View {
        let grid = Array(repeating:GridItem(.flexible(),spacing:6),count:wide ? 2:4)
        return LazyVGrid(columns:grid,spacing:8) {
            action("Карандаш","pencil",chosen:pencil) { dismissChoices(); pencil.toggle() }
            action("Стереть","eraser") { enter(0) }.disabled(!editable)
            action("Отменить","arrow.uturn.backward") {
                dismissChoices()
                guard var copy = latest else { return }
                copy.undo()
                selected = game.cells.indices.first { game.cells[$0] != copy.cells[$0] || game.notes[$0] != copy.notes[$0] } ?? selected
                update(copy)
            }.disabled(!game.canUndo)
            action("Подсказка","lightbulb") {
                dismissChoices()
                guard var copy = latest else { return }
                if let cell = copy.hint(at:selected) {
                    selected = cell
                    pencil = false
                    update(copy)
                }
            }
        }
    }

    private func action(_ title:String,_ symbol:String,chosen:Bool = false,perform:@escaping ()->Void) -> some View {
        Button(action:perform) {
            VStack(spacing:5) {
                InkGlyph(symbol,size:21).font(.system(size:19))
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth:.infinity).frame(height:58)
            .foregroundStyle(chosen ? paper.color:paper.print)
            .background(chosen ? paper.print:Color.clear,in:RoundedRectangle(cornerRadius:InkMode.active ? 0:9))
            .contentShape(Rectangle())
        }.accessibilityAddTraits(chosen ? .isSelected:[])
    }

    private func enter(_ digit:Int) {
        dismissChoices()
        guard let selected, editable, var copy = latest else { return }
        if copy.enter(digit,at:selected,pencil:pencil) { update(copy) }
    }
}

private struct SudokuGrid:View {
    let game:SudokuGame
    let paper:Paper
    let side:CGFloat
    let check:Bool
    @Binding var selected:Int?

    private var step:CGFloat { side/9 }
    private var accent:Color {
        if InkMode.active { return paper.print }
        return paper == .night ? Color(red:0.59,green:0.81,blue:0.79) : Color(red:0.06,green:0.34,blue:0.35)
    }

    var body:some View {
        ZStack(alignment:.topLeading) {
            Rectangle().fill(paper == .night && !InkMode.active ? Color.white.opacity(0.025):Color.white.opacity(0.28))
            ForEach(0..<81,id:\.self) { index in
                cell(index)
                    .position(x:(CGFloat(index%9)+0.5)*step,y:(CGFloat(index/9)+0.5)*step)
            }
            lines.allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private var lines:some View {
        Canvas { context,size in
            for i in 0...9 {
                let v = CGFloat(i)*size.width/9
                var path = Path()
                path.move(to:CGPoint(x:v,y:0))
                path.addLine(to:CGPoint(x:v,y:size.height))
                path.move(to:CGPoint(x:0,y:v))
                path.addLine(to:CGPoint(x:size.width,y:v))
                let heavy = i%3 == 0
                context.stroke(path,with:.color(paper.print.opacity(heavy ? 0.87:0.35)),lineWidth:heavy ? 2:0.7)
            }
        }
    }

    private func background(_ i:Int) -> Color {
        guard let s = selected, !game.solved else { return .clear }
        if i == s { return accent.opacity(0.19) }
        if game.cells[s] != 0, game.cells[i] == game.cells[s] { return accent.opacity(0.15) }
        let peer = i/9 == s/9 || i%9 == s%9 || (i/27 == s/27 && (i%9)/3 == (s%9)/3)
        return peer ? paper.print.opacity(0.066):.clear
    }

    private func cell(_ i:Int) -> some View {
        let value = game.cells[i]
        let fixed = game.givens[i] != 0
        let focus = i == selected && !game.solved
        let wrong = check && value != 0 && !fixed && value != game.solution[i]
        let duplicate = game.isConflict(i)
        let warning = wrong || duplicate
        let red = paper == .night ? Color(red:1,green:0.57,blue:0.51):Color(uiColor:InkColor.seal.dye)
        let tone = warning && !InkMode.active ? red : (fixed ? paper.print:accent)
        return Button { selected = i } label: {
            ZStack {
                Rectangle().fill(background(i))
                if value != 0 {
                    Text(String(value))
                        .font(.system(size:step*0.55,weight:fixed ? .semibold:.regular,design:fixed ? .serif:.rounded))
                        .monospacedDigit().foregroundStyle(tone)
                        .underline(warning,color:tone)
                } else if game.notes[i] != 0 {
                    notes(game.notes[i])
                }
                if focus { Rectangle().inset(by:1.75).stroke(accent,lineWidth:2) }
            }.frame(width:step,height:step).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Строка \(i/9+1), столбец \(i%9+1), \(cellName(i))")
        .accessibilityHint(warning ? "Проверьте цифру" : fixed ? "Задано в условии":"")
        .accessibilityAddTraits(focus ? .isSelected:[])
    }

    private func cellName(_ i:Int) -> String {
        if game.cells[i] != 0 { return String(game.cells[i]) }
        if game.notes[i] == 0 { return "пусто" }
        let marks = (1...9).filter { game.notes[i] & (1 << $0) != 0 }.map { String($0) }
        return "пометки " + marks.joined(separator:", ")
    }

    private func notes(_ mask:Int) -> some View {
        let small = step/3
        return ZStack(alignment:.topLeading) {
            ForEach(1...9,id:\.self) { digit in
                if mask & (1 << digit) != 0 {
                    Text(String(digit)).font(.system(size:small*0.76,weight:.medium,design:.rounded))
                        .foregroundStyle(paper.print.opacity(0.82))
                        .position(x:(CGFloat((digit-1)%3)+0.5)*small,y:(CGFloat((digit-1)/3)+0.5)*small)
                }
            }
        }.frame(width:step,height:step)
    }
}
