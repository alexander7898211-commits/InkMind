import SwiftUI

struct MergePlay:View {
    let game:MergeGame
    let bestScore:Int
    let bestTile:Int
    let back:()->Void
    let update:(MergeGame)->Void

    @AppStorage("paper") private var paper = Paper.paper
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var restarting = false
    @State private var instructions = false
    @State private var flight = [MergeGame.Motion]()
    @State private var landed = false
    @State private var stepID = 0

    var body:some View {
        VStack(spacing:0) {
            header
            Hairline()
            GeometryReader { area in
                let size = area.size
                if size.width >= 706 && size.width > size.height {
                    let side = max(160,min(740,size.width-308,size.height-32))
                    HStack(spacing:28) {
                        board(side)
                        ScrollView {
                            VStack(spacing:22) {
                                stats(wide:true)
                                FolioMark()
                                controls
                            }.padding(.vertical,14).frame(width:242).frame(minHeight:size.height)
                        }.frame(width:242).scrollBounceBehavior(.basedOnSize)
                    }.frame(width:size.width,height:size.height)
                } else {
                    let side = max(146,min(720,size.width-24,size.height-196))
                    VStack(spacing:14) {
                        stats(wide:false)
                        board(side)
                        controls
                    }
                    .frame(width:min(720,max(210,size.width-24)),height:size.height)
                    .frame(maxWidth:.infinity)
                }
            }
        }
        .buttonStyle(.plain)
        .alert("Как играть",isPresented:$instructions) {
            Button("Понятно",role:.cancel) {}
        } message:{
            Text("Проведи по полю или нажми стрелку. Все числа сдвинутся к выбранному краю. Две одинаковые плитки станут одной, а их сумма добавится к счёту. За ход плитка объединяется лишь раз. После сдвига появится 2 или 4. Собери 2048 и продолжай до нового рекорда.")
        }
        .task(id:stepID) {
            guard !flight.isEmpty else { return }
            // Let SwiftUI lay out a new set of tiles at the original positions.
            // A new swipe cancels this task and starts from the committed board.
            do { try await Task.sleep(for:.milliseconds(12)) } catch { return }
            withAnimation(.easeOut(duration:0.11)) { landed = true }
            do { try await Task.sleep(for:.milliseconds(112)) } catch { return }
            flight = []
        }
    }

    private var header:some View {
        HStack(spacing:6) {
            Button(action:back) {
                HStack(spacing:5) {
                    Image(systemName:"chevron.left")
                    ViewThatFits(in:.horizontal) {
                        Text("Игры").font(.headline).fixedSize()
                        EmptyView()
                    }
                }.frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }.accessibilityLabel("К играм")
            Spacer(minLength:0)
            Text("2048").font(.system(.title,design:.serif).weight(.bold)).lineLimit(1)
            Spacer(minLength:0)
            Button { instructions = true } label:{
                Image(systemName:"questionmark.circle").font(.title2).frame(width:44,height:44)
            }.accessibilityLabel("Как играть")
            Button { restarting = true } label:{
                Image(systemName:"plus.square").font(.title2).frame(width:44,height:44)
            }
            .accessibilityLabel("Новая партия")
            .confirmationDialog("Начать новую партию?",isPresented:$restarting,titleVisibility:.visible) {
                Button("Начать заново",role:.destructive) { commit(MergeGame()) }
                Button("Отмена",role:.cancel) {}
            } message:{ Text("Текущее поле будет заменено. Рекорды и достижения сохранятся.") }
        }.padding(.horizontal,16).padding(.vertical,8)
    }

    private func stats(wide:Bool) -> some View {
        let columns = Array(repeating:GridItem(.flexible(),spacing:5),count:wide ? 2:4)
        return LazyVGrid(columns:columns,spacing:22) {
            metric("Счёт",game.score)
            metric("Плитка",game.highest)
            metric("Лучший счёт",max(game.score,bestScore))
            metric("Рекорд плитки",max(game.highest,bestTile))
        }
    }

    private func metric(_ caption:String,_ value:Int) -> some View {
        VStack(spacing:2) {
            Text(String(value)).font(.system(.title2,design:.serif).weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.55)
            Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
        }.accessibilityElement(children:.ignore).accessibilityLabel(caption).accessibilityValue(String(value))
    }

    private var controls:some View {
        VStack(spacing:8) {
            if game.finished {
                Button { restarting = true } label:{
                    Label("Ходов нет · Начать заново",systemImage:"arrow.counterclockwise")
                        .padding(.horizontal,8).frame(minHeight:36)
                }
            } else if game.highest >= 2048 {
                Text("2048 собрано! Цель — \(String(game.highest*2))")
                    .foregroundStyle(Color(uiColor:InkColor.seal.printed(on:paper)))
            } else {
                Text(game.moves == 0 ? "Сдвигай числа к краю поля" : "Ходов \(game.moves)  ·  Слияний \(game.merges)")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing:4) {
                arrow(.left,"left","Влево",.leftArrow)
                arrow(.up,"up","Вверх",.upArrow)
                arrow(.down,"down","Вниз",.downArrow)
                arrow(.right,"right","Вправо",.rightArrow)
                Button {
                    var copy = game
                    if copy.undo() { commit(copy) }
                } label:{
                    Image(systemName:"arrow.uturn.backward")
                        .frame(width:44,height:44).contentShape(Rectangle())
                }.disabled(!game.canUndo).accessibilityLabel("Отменить ход")
                    .keyboardShortcut("z",modifiers:.command)
            }.font(.body.weight(.medium))
        }.font(.subheadline).lineLimit(1).minimumScaleFactor(0.65)
    }

    private func arrow(_ direction:MergeGame.Direction,_ icon:String,_ title:String,_ key:KeyEquivalent) -> some View {
        Button { move(direction) } label:{
            Image(systemName:"arrow."+icon).frame(width:44,height:44)
                .background(paper.print.opacity(0.055),in:RoundedRectangle(cornerRadius:InkMode.active ? 0:8))
                .contentShape(Rectangle())
        }.disabled(game.finished).accessibilityLabel(title).keyboardShortcut(key,modifiers:[])
    }

    private var spokenBoard:String {
        (0..<4).map { row in
            let values = game.cells[(row*4)..<(row*4+4)].map { $0 == 0 ? "пусто":String($0) }
            return "Ряд \(row+1). " + values.joined(separator:", ")
        }.joined(separator:". ")
    }

    private func board(_ side:CGFloat) -> some View {
        let stride = side/4
        let width = stride*0.91
        return ZStack(alignment:.topLeading) {
            ForEach(0..<16,id:\.self) { i in
                Rectangle().fill(paper.print.opacity(0.035))
                    .overlay(Rectangle().strokeBorder(paper.print.opacity(0.22),lineWidth:0.6))
                    .frame(width:width,height:width)
                    .position(center(i,stride))
            }
            if flight.isEmpty || reduced || InkMode.active {
                ForEach(0..<16,id:\.self) { i in
                    if game.cells[i] != 0 {
                        tile(game.cells[i],width).position(center(i,stride))
                    }
                }
            } else {
                ZStack(alignment:.topLeading) {
                    ForEach(flight,id:\.start) { path in
                        tile(path.value,width).position(center(landed ? path.end:path.start,stride))
                    }
                }.frame(width:side,height:side).id(stepID)
            }
        }
        .frame(width:side,height:side)
        .overlay(Rectangle().strokeBorder(paper.print.opacity(0.55),lineWidth:1))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:16).onEnded { event in
            let d = event.translation
            if abs(d.width) > abs(d.height) { move(d.width < 0 ? .left:.right) }
            else if abs(d.height) >= 10 { move(d.height < 0 ? .up:.down) }
        })
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Поле четыре на четыре")
        .accessibilityValue(spokenBoard)
        .accessibilityHint("Для хода нажми одну из стрелок")
    }

    private func center(_ index:Int,_ stride:CGFloat) -> CGPoint {
        CGPoint(x:(CGFloat(index%4)+0.5)*stride,y:(CGFloat(index/4)+0.5)*stride)
    }

    // Typeset each number like a small bookplate. The ink changes in pairs
    // of ranks. Larger numbers carry a second rule and a printer's mark.
    private func tile(_ value:Int,_ width:CGFloat) -> some View {
        let rank = value.trailingZeroBitCount
        let dyes:[InkColor] = [.graphite,.navy,.forest,.brown,.seal]
        let ink = Color(uiColor:dyes[min((rank-1)/2,dyes.count-1)].printed(on:paper))
        let reverse = rank >= 7
        let type = reverse ? paper.color:ink
        return ZStack {
            paper.color
            ink.opacity(reverse ? 1:(rank.isMultiple(of:2) ? 0.15:0.045))
            Rectangle().strokeBorder(type.opacity(0.65),lineWidth:rank >= 5 ? 1.4:0.75)
                .padding(reverse ? width*0.04:0)
            if rank >= 3 {
                VStack(spacing:0) {
                    Rectangle().frame(width:width*0.32,height:0.8)
                    Spacer()
                    if rank >= 5 {
                        Rectangle().frame(width:width*0.05,height:width*0.05).rotationEffect(.degrees(45))
                    } else {
                        Rectangle().frame(width:width*0.32,height:0.8)
                    }
                }.padding(.vertical,width*0.16)
            }
            Text(String(value)).font(.system(size:width*0.49,weight:.semibold,design:.serif))
                .lineLimit(1).minimumScaleFactor(0.28).padding(.horizontal,width*0.09)
        }.foregroundStyle(type).frame(width:width,height:width)
    }

    private func move(_ direction:MergeGame.Direction) {
        var next = game
        let route = next.move(direction)
        guard !route.isEmpty else { return }
        commit(next,route:route)
    }

    private func commit(_ next:MergeGame,route:[MergeGame.Motion] = []) {
        stepID += 1
        landed = false
        flight = reduced || InkMode.active ? []:route
        update(next)
    }
}
