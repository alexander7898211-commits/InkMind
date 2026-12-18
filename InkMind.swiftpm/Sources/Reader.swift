import SwiftUI
import PDFKit

struct Reader: View {
    let book: Book
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var meter: ReadingMeter
    @State private var seeking = false
    @State private var timing = false
    @State private var direction = 0
    @State private var animationID = UUID()
    @State private var showDictionary = false
    @State private var drawingEditor = false
    @State private var sticker: Annotation?
    @State private var pendingSticker: Data?
    @State private var stickerTask: Task<Void, Never>?
    @StateObject private var notes: Notebook
    @StateObject private var marks: Marks
    @StateObject private var answer = AnswerSession()
    @StateObject private var turns = PageTurns()
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @AppStorage("warmth") private var warmth = 0.0
    @AppStorage("printColor") private var printColor = InkColor.graphite
    @AppStorage("circle") private var circle = InkColor.seal
    @AppStorage("font") private var typeface = Typeface.georgia
    @AppStorage("size") private var size = 23.0
    @AppStorage("spacing") private var spacing = 7.0
    @AppStorage("letterSpacing") private var tracking = 0.0
    @AppStorage("margin") private var margin = 52.0
    @AppStorage("spread") private var spread = false
    @AppStorage("inlinePictures") private var inlinePictures = true
    @AppStorage("inkAnimation") private var animation = true
    @AppStorage("eraserMode") private var eraseMode = EraseMode.whole
    @AppStorage("pigment") private var pigment = Pigment.graphite
    @State private var index: Int
    @State private var offset: Double
    @State private var twoVisible=false
    @State private var leaf = 1
    @State private var leafCount = 1
    @State private var visible = NSRange(location: 0, length: 1)
    @State private var game: DrawnBoard?
    @State private var figure = ""
    @State private var footnote:String?
    @State private var jumpID = UUID()
    @AppStorage("inferenceMode") private var aiMode = InferenceMode.automatic
    @AppStorage("eInk") private var eInk = false
    @State private var selecting = false
    @State private var tool: MarkTool?
    @State private var editing: Annotation?
    @State private var moving=false
    @State private var chosenSticker:Annotation?
    @State private var clip:BookClip?
    @State private var inserted:PadFile?
    @State private var backward=false
    @State private var leaving=0
    @State private var extraIndex=0
    @AppStorage("nibWidth") private var nib=2.4
    @AppStorage("highlightWidth") private var highWidth=31.0
    @AppStorage("sideTools") private var sideTools=true
    @AppStorage("leftHand") private var leftHand=false
    @State private var hidden=Set<MarkTool>()
    @State private var quiet = false
    @State private var showAppearance = false
    @State private var showSettings = false
    @State private var showNotes = false
    @State private var navigation: NavTab?
    @State private var warning: String?
    @State private var followUp = false
    @State private var skip = false

    init(book: Book) {
        self.book = book
        _meter = StateObject(wrappedValue: ReadingMeter(book: book))
        _notes = StateObject(wrappedValue: Notebook(book: book))
        _marks = StateObject(wrappedValue: Marks(book))
        let page = min(book.count - 1, Int(book.position))
        _index = State(initialValue: page)
        let stop = ReadingStop.previous(book.positionKey, position: book.position)
        _offset = State(initialValue: book.isPDF ? 0 : (stop?.fraction ?? (book.position - Double(page))))
    }

    private var style: Typography {
        Typography(paper: paper, typeface: typeface, printColor: printColor, size: size, spacing: spacing, margin: margin, tracking: tracking, inlinePictures:inlinePictures)
    }

    private var ribbon: Annotation? {
        marks.items.first { $0.bookmark == true && $0.section == index &&
            (book.isPDF || NSLocationInRange($0.range.location, visible)) }
    }

    private var page: some View {
        let id = jumpID
        return PageSurface(book: book, stopLine: meter.stopLine, index: index, initialOffset: offset, jumpID: id, style: style, spread: spread,
            selecting: selecting && aiMode != .disabled, circle: circle, tool: tool, pigment: InkMode.active ? .graphite : pigment, pendingSticker: pendingSticker,
            choosingSticker:moving,strokeWidth:strokeWidth,onClip:{image in pick(nil);clip=BookClip(image:image)},intercept:intercept,
            marks: quiet ? [] : marks.items.filter { $0.section == index && $0.bookmark != true && (!hidden.contains($0.tool) || (moving && $0.tool == .sticker)) },
            onTransform:{ item in marks.save(item); if moving {chosenSticker=item} },
            eraseMode: eraseMode, onTrim: { items in marks.trim(items) },
            onMark: { mark, erase in
                warning = nil
                if !erase && mark.range.length > 0 { meter.stopLine.mark(mark.range.location) }
                if erase { marks.save(mark, delete: true) }
                else if mark.tool == .sticker {
                    if pendingSticker != nil {
                        var moved=mark
                        if let prior=chosenSticker {moved.id=prior.id;moved.date=prior.date;moved.stickerScale=prior.stickerScale;moved.stickerAngle=prior.stickerAngle}
                        marks.save(moved)
                        pick(nil)
                    } else if moving {
                        chosenSticker=mark;warning="Тяните стикер или поверните двумя пальцами"
                    } else { sticker = mark; drawingEditor = true }
                } else if mark.tool == .note { editing = mark }
                else if mark.tool == .favorite && marks.items.contains(where: { $0.id == mark.id }) { editing = mark }
                else { var item=mark;item.strokeWidth=strokeWidth;marks.save(item) }
            }, onGame: { grid in
                marks.removeBoard(grid.ids)
                game = grid
            }, onFigure: { title in
                figure = title
                navigation = .figures
            }, onFootnote: { footnote=$0 }, turns: turns, passage: answer.error == nil ? answer.passage : nil,
            requestID: answer.requestID, reply: answer.reply, animated: animation && !reduceMotion && !voiceOver && !skip,
            script: animation && !voiceOver, onSelection: { passage in
                warning = nil
                skip = false
                meter.stopLine.mark(passage.range.location)
                if InferenceMode.enabled { answer.select(passage) }
            }, onError: { warning = $0 }, onPlace: { page, count, value, range in
                guard jumpID == id else { return }
                leaf = page
                leafCount = count
                visible = range
                offset = value
                UserDefaults.standard.set(Double(index) + value, forKey: book.positionKey)
            }, onSize: { size, count in
                twoVisible=count==2
                meter.measure(size: size, columns: count, style: style)
            }, onStep: { step, sample in
                footnote=nil
                meter.moved(sample: sample, forward: step > 0)
                if !reduceMotion {
                    direction = step
                    animationID = UUID()
                }
            }, onTurn: { go(index + $0, $0 < 0 && !book.isPDF ? 0.99999 : 0) },
            onCenter: { if footnote != nil {footnote=nil} else {quiet.toggle()} }, onRestore: { answer.close() })
            .overlay {
                if direction != 0 && !InkMode.active { PageTurn(direction: direction).id(animationID) }
            }
            .overlay(alignment: .bottom) {
                if eInk, answer.passage != nil, answer.error == nil {
                    TypewriterTab(text: answer.reply ?? "", animated: animation && !skip,
                                  close: { answer.close() }).id(answer.requestID)
                } else if let footnote { footnotePanel(footnote) }
            }
            .onChange(of: aiMode) { _, value in
                if value == .disabled { answer.close(); selecting = false; followUp = false }
                else if answer.pending { answer.retry() }
            }
            .onChange(of:jumpID){_,_ in footnote=nil}
            .onChange(of:tool){_,_ in footnote=nil}
            .onChange(of:selecting){_,_ in footnote=nil}
    }

    private func footnotePanel(_ value:String)->some View {
        HStack(alignment:.top,spacing:10) {
            ScrollView {
                Text(value).font(.system(size:max(17,min(24,size*0.85)),design:.serif))
                    .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.vertical,9)
            }.frame(maxHeight:168).fixedSize(horizontal:false,vertical:true)
                .scrollBounceBehavior(.basedOnSize)
            Button{footnote=nil}label:{ Image(systemName:"xmark").frame(width:44,height:44) }
                .accessibilityLabel("Закрыть сноску")
        }.padding(.leading,22).padding(.trailing,10).padding(.vertical,10)
            .foregroundStyle(paper.print).background(paper.color)
            .overlay(alignment:.top){Rectangle().fill(paper.print.opacity(0.35)).frame(height:1)}
            .frame(maxWidth:820).padding(.horizontal,18)
            .id(value)
    }

    private var reading: Bool {
        scenePhase == .active && !showAppearance && !showSettings && !showNotes && !showDictionary &&
            navigation == nil && editing == nil && !followUp && game == nil && !drawingEditor && !timing &&
            inserted == nil && clip == nil && tool == nil && answer.passage == nil && !seeking && footnote == nil && !selecting
    }

    private var layout: some View {
        GeometryReader { geo in
            let portrait = geo.size.height >= geo.size.width
            let bottom: CGFloat = 82
            VStack(spacing: 0) {
                Group {
                    if quiet {FocusHeader(paper:paper){quiet=false}}
                    else {header}
                }.frame(height:52)
                HStack(spacing:0) {
                    if !quiet {readingRail}
                    page.overlay(alignment:.trailing){
                        if let tool,sideTools && leftHand && !quiet && !moving {
                            MarginTools(paper:paper,tool:tool,pick:{pick($0)})
                        }
                    }
                }
                footer(portrait: portrait).frame(height: bottom).opacity(quiet ? 0 : 1)
                    .allowsHitTesting(!quiet).overlay{if quiet {simpleFooter}}.zIndex(2)
            }
            .overlay {
                if let game {
                    PaperGame(grid: game) { self.game = nil }
                        .transition(.opacity)
                        .padding(.top, 52).padding(.bottom, bottom)
                        .background(PaperStock(paper: paper))
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.62), value: game != nil)
        .printed(on: paper, shade: shade)
        .overlay {
            if direction != 0 && InkMode.active {PageTurn(direction:direction).id(animationID).ignoresSafeArea()}
        }
        .statusBarHidden(quiet)
        .overlay(alignment:.top) { if !quiet {BadgeToast(paper:paper)} }
        .onChange(of:scenePhase,initial:true) { old, phase in
            meter.foreground(phase == .active)
            if old != .active && phase == .active { turns.page?.welcomeBack() }
        }
        .onChange(of: reading, initial: true) { _, flag in meter.active(flag) }
        .onChange(of:answer.pending) { _, flag in if !flag { meter.sampleUsage() } }
        .onChange(of:drawingEditor) { _, flag in if !flag { meter.sampleUsage() } }
        .onDisappear { meter.stop(); stickerTask?.cancel() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                if !Task.isCancelled { meter.checkpoint() }
            }
        }
    }

    var body: some View {
        layout
        #if INK_CHECK && targetEnvironment(simulator)
        .task {
            try? await Task.sleep(for: .seconds(1))
            selecting = true
            if let passage = SimulatorCheck.sample(book) { answer.sample(passage) }
        }
        #else
        .task(id: answer.requestID) { await answer.fetch(notes) }
        #endif
        .onAppear {hidden=Set((UserDefaults.standard.stringArray(forKey:"hide."+book.id.uuidString) ?? []).compactMap(MarkTool.init(rawValue:)))}
        .onChange(of:hidden){_,v in UserDefaults.standard.set(v.map(\.rawValue),forKey:"hide."+book.id.uuidString)}
        .sheet(item:$clip){piece in ClipOptions(image:piece.image,book:book,section:index,offset:visible.location)}
        .fullScreenCover(item:$inserted,onDismiss:{
            let step=leaving
            leaving=0
            if step != 0 {turns.page?.turn(step,skipInsert:true)}
        }){pad in PadEditor(pad:pad,initial:extraIndex,turn:{step in
            leaving=backward ? (step<0 ? -1:0) : (step>0 ? 1:0)
        })}
        .sheet(isPresented: $showNotes) { NotesView(notes: notes) }
        .sheet(isPresented: $showDictionary) { DictionaryView() }
        .sheet(isPresented: $showSettings) {
            AISettings { if InferenceMode.enabled && answer.error != nil { answer.retry() } }
        }
        .sheet(item: $editing) { mark in MarkEditor(mark: mark) { marks.save($0) } }
        .sheet(item: $navigation, onDismiss: { figure = "" }) { [figure] tab in
            BookNavigation(book: book, index: index, visible: visible, marks: marks, tab: tab, figure: figure, jump: go)
        }
        .sheet(isPresented: $followUp) {
            if let passage = answer.passage {
                HandwrittenQuestion(passage: passage) { question in
                    skip = false
                    answer.followUp(question)
                }
            }
        }
        .sheet(isPresented: $drawingEditor, onDismiss: {
            if !moving && tool == .sticker && pendingSticker == nil { tool = .pencil }
            sticker = nil
        }) {
            StickerEditor(mark: sticker,move:{
                moving=true;tool = .sticker;warning="Тяните стикер • Два пальца для размера и поворота"
                pendingSticker=nil;chosenSticker=nil
            }) { data in
                if var item = sticker {
                    item.sticker = data
                    marks.save(item)
                } else {
                    pendingSticker = data
                    warning = "Коснитесь страницы, чтобы разместить стикер"
                }
            } remove: {
                if let sticker { marks.save(sticker, delete: true) }
            }
        }
        .alert("Записи", isPresented: Binding(get: { notes.error != nil || marks.error != nil || meter.storageWarning != nil },
            set: { if !$0 { notes.error = nil; marks.error = nil; meter.storageWarning = nil } })) {
            Button("Закрыть") {}
        } message: { Text(marks.error ?? notes.error ?? meter.storageWarning ?? "") }
    }

    private func pick(_ mode: MarkTool?) {
        stickerTask?.cancel()
        moving=false;chosenSticker=nil
        if let mode {hidden.remove(mode)}
        tool = mode
        warning = nil
        pendingSticker = nil
        if mode == .sticker {
            sticker = nil
            stickerTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(810))
                if !Task.isCancelled && tool == .sticker { drawingEditor = true }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 2) {
            Button { dismiss() } label: { symbol("chevron.backward") }.accessibilityLabel("Библиотека")
            Button { navigation = .contents } label: { symbol("list.bullet") }.accessibilityLabel("Оглавление и поиск")
            Text(book.title).font(.system(.subheadline, design: .serif)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 7).foregroundStyle(.secondary)
            Button { toggleBookmark() } label: {
                symbol(ribbon == nil ? "bookmark" : "bookmark.fill")
                    .foregroundStyle(Color(uiColor: (ribbon?.pigment ?? .graphite).color(paper == .night)))
            }.accessibilityLabel(ribbon == nil ? "Добавить закладку" : "Снять закладку")
            Button{pick(nil);selecting=false;answer.close();quiet=true}label:{symbol("rectangle.dashed")}.accessibilityLabel("Только текст")
        }.padding(.horizontal, 10)
    }

    @AppStorage("railOpacity") private var railOpacity=0.94
    private var readingRail:some View {
        let shape=RoundedRectangle(cornerRadius:InkMode.active ? 0:15)
        return ScrollView(.vertical,showsIndicators:false) {
            VStack(spacing:4) {
                railButton("Пометки",active:tool != nil) {
                    answer.close();selecting=false
                    pick(tool == nil ? .pencil:nil)
                } icon: { InkGlyph("pencil") }
                if aiMode != .disabled {
                    railButton(answer.passage != nil ? (eInk ? "Закрыть ответ" : "Вернуть текст"):"Обводка для ИИ",active:selecting || answer.passage != nil) {
                        pick(nil)
                        if answer.passage != nil {answer.close();selecting=false}
                        else {selecting.toggle()}
                    } icon: {
                        if answer.passage == nil {QuillIcon()} else {InkGlyph("arrow.uturn.backward")}
                    }
                }
                Hairline().frame(width:26).padding(.vertical,3)
                railButton("Шрифт и свет",active:showAppearance) {
                    showAppearance=true
                } icon: {Text("Aa").font(.system(.title3,design:.serif))}
                .popover(isPresented:$showAppearance){appearance}
                menu
                if let tool,sideTools && !leftHand && !moving {
                    Hairline().frame(width:26).padding(.vertical,3)
                    ForEach(MarkTool.tools,id:\.self){mode in
                        railButton(mode.rawValue,active:tool==mode){pick(mode)} icon:{InkGlyph(mode.symbol)}
                    }
                }
            }.padding(4).background(paper.color.opacity(InkMode.active ? 1:railOpacity),in:shape)
                .overlay(shape.stroke(paper.print.opacity(0.17),lineWidth:0.8))
                .shadow(color:.black.opacity(0.05),radius:3,y:2).padding(.vertical,6)
        }.frame(width:62).buttonStyle(.plain)
    }

    private func railButton<Icon:View>(_ label:String,active:Bool,action:@escaping ()->Void,@ViewBuilder icon:()->Icon)->some View {
        Button(action:action) {
            icon().frame(width:44,height:44)
                .foregroundStyle(active ? paper.color:paper.print)
                .background(active ? paper.print:.clear,in:RoundedRectangle(cornerRadius:InkMode.active ? 0:11))
                .contentShape(Rectangle())
        }.accessibilityLabel(label).accessibilityAddTraits(active ? .isSelected:[])
    }

    private func symbol(_ name: String) -> some View {
        InkGlyph(name).font(.body).frame(width: 40, height: 44)
    }

    private var menu: some View {
        Menu {
            if answer.passage != nil {
                if let item = notes.entries.first(where: { $0.id == answer.noteID }) {
                    Button(item.saved ? "Снять закладку ответа" : "Сохранить ответ") {
                        var edited = item
                        edited.saved.toggle()
                        notes.update(edited)
                    }
                    Button("Задать вопрос от руки") { followUp = true }
                }
                if answer.reply != nil && !skip && !reduceMotion && animation {
                    Button("Показать сразу") { skip = true }
                }
                Menu("Спросить иначе") {
                    ForEach(ReadingAction.allCases, id: \.self) { action in
                        Button(action.rawValue) { skip = false; answer.ask(action) }
                    }
                }
                Divider()
            }
            if !book.isPDF {
                Picker("Горизонтально",selection:$spread) {
                    Label("Одна страница",systemImage:"doc").tag(false)
                    Label("Разворот",systemImage:"book").tag(true)
                }
            }
            Button{newLeaf()}label:{Label("Чистый лист после страницы",systemImage:"doc.badge.plus")}
            Button{answer.close();selecting=false;pick(.capture)}label:{Label("Вырезать фрагмент",systemImage:"scissors")}
            layersMenu
            Button { navigation = .entities } label: { Label("X-Ray", systemImage: "person.text.rectangle") }
            Button { navigation = .marks } label: { Label("Закладки, избранное и пометки", systemImage: "bookmark") }
            Button { marks.undo() } label: { Label("Отменить действие", systemImage: "arrow.uturn.backward") }.disabled(!marks.canUndo)
            if !book.isPDF {
                Button { navigation = .figures } label: { Label("Рисунки и таблицы", systemImage: "photo") }
            }
            Button { showDictionary = true } label: { Label("Мой словарь", systemImage: "text.book.closed") }
            Button { showNotes = true } label: { Label("История ИИ", systemImage: "clock") }
            Button { showSettings = true } label: { Label("Настройки ИИ", systemImage: "gearshape") }
        } label: { symbol("ellipsis") }.accessibilityLabel("Меню книги")
    }

    private var currentPage: Int { meter.map.page(index, book.isPDF ? 0 : visible.location) }

    private var ticks: [(Int,Color,String)] {
        marks.items.filter { $0.bookmark == true }.map { item in
            (meter.map.page(item.section, item.range.location), Color(uiColor: item.pigment.color(paper == .night)), item.bookmarkName)
        }
    }

    private var timeLabel: String {
        if let n = meter.record.estimate(meter.map.remaining(from:currentPage)) { return "Осталось \(n) мин" }
        return "Изучаю темп чтения"
    }

    private var chapterLabel: String? {
        guard let i = meter.map.chapter(currentPage), let units = meter.map.chapterRemaining(currentPage),
              let minutes = meter.record.estimate(units) else { return nil }
        return "До конца \(meter.map.chapters[i].kind) · \(minutes) мин"
    }

    @ViewBuilder private func footer(portrait: Bool) -> some View {
        if let message = answer.error {
            HStack {
                Text(message).font(.footnote).lineLimit(3)
                Button("Настроить") { showSettings = true }
                Button("Повторить") { answer.retry() }
            }.padding(.horizontal)
        } else if answer.passage != nil {
            FolioMark().opacity(0.65)
        } else if moving {
            HStack(spacing:18) {
                Text(warning ?? "Выберите стикер")
                if let chosenSticker {Button("Удалить",role:.destructive){marks.save(chosenSticker,delete:true);pick(nil)}}
                Button("Отмена"){pick(nil)}
            }.font(.subheadline)
        } else if let tool,sideTools {
            HStack(spacing:16) {
                Button{marks.undo()}label:{symbol("arrow.uturn.backward")}.disabled(!marks.canUndo)
                if tool == .erase { EraserPicker() }
                else if !InkMode.active { Menu {
                    Picker("Цвет",selection:$pigment){ForEach(Pigment.allCases,id:\.self){Text($0.rawValue)}}
                }label:{Circle().fill(Color(uiColor:pigment.color(paper == .night))).frame(width:24,height:24)} }
                if tool.freehand || tool == .highlight || tool == .underline {
                    Slider(value:tool == .highlight ? $highWidth:$nib,in:tool == .highlight ? 8...65:0.6...10).frame(maxWidth:175)
                }
                Text(warning ?? (tool == .capture ? "Обведите фрагмент":tool.rawValue)).font(.footnote).lineLimit(2)
                Spacer()
                layersMenu
                Button("Готово"){pick(nil)}
            }.padding(.horizontal,18)
        } else if let tool {
            ToolRibbon(tool:tool, paper:paper, warning:warning, pigment:$pigment,
                       canUndo:marks.canUndo, undo:{ marks.undo() }, choose:{ pick($0) },
                       finish:{ pick(nil) }).padding(.horizontal, 10)
        } else {
            VStack(spacing: 0) {
                HStack(spacing:8) {
                    Button { turns.turn(-1) } label: { symbol("chevron.left") }
                        .disabled(index == 0 && leaf == 1).accessibilityLabel("Назад")
                    if selecting {
                        Spacer()
                        Text(warning ?? "Обведите слово · ? — объяснить абзац · ♡ — в избранное")
                            .multilineTextAlignment(.center).lineLimit(3)
                        Spacer()
                    } else {
                        Button { navigation = .contents } label: {
                            if meter.map.count > 0 {
                                Text("\(twoVisible && !book.isPDF ? "Разворот" : "Стр.") \(currentPage + 1) из \(meter.map.count)")
                                    .monospacedDigit()
                            } else { Text("Часть \(index + 1) из \(book.count)") }
                        }
                        Spacer()
                        if !portrait { FolioMark(); Spacer() }
                        Button { timing = true } label: {
                            VStack(alignment:.trailing,spacing:2) {
                                Text(timeLabel).monospacedDigit()
                                if let chapterLabel { Text(chapterLabel).font(.caption).foregroundStyle(.secondary) }
                            }.lineLimit(1).minimumScaleFactor(0.78)
                        }
                            .popover(isPresented:$timing) {
                                VStack(alignment:.leading,spacing:10) {
                                    Text("До конца книги").font(.system(.title3,design:.serif))
                                    Text(timeLabel).bold()
                                    if let chapterLabel, let i = meter.map.chapter(currentPage) {
                                        Text(meter.map.chapters[i].title).font(.headline).lineLimit(2)
                                        Text(chapterLabel)
                                    }
                                    Hairline()
                                    if let rate = meter.record.pagesPerMinute(meter.map) {
                                        Text("\(rate, format: .number.precision(.fractionLength(2))) стр./мин")
                                            .font(.system(.title,design:.serif)).monospacedDigit()
                                        Text("Темп для текущей вёрстки. Учтено последних переходов вперёд — \(min(16,meter.record.samples)).")
                                    } else {
                                        Text("Скорость в страницах в минуту появится после двух обычных перелистываний вперёд.")
                                    }
                                    Text("Время рассчитывается до конца книги. Поиск по шкале, возвраты, быстрое листание и долгие остановки пропускаются.")
                                    Hairline()
                                    Text("Вы читали · \(ReadingDates.duration(meter.record.seconds))")
                                        .foregroundStyle(.secondary)
                                }.font(.subheadline).padding(20).frame(width:310).printed(on:paper)
                            }
                    }
                    Button { turns.turn(1) } label: { symbol("chevron.right") }
                        .disabled(index + 1 >= book.count && leaf >= leafCount && extra(at:currentPage)==nil).accessibilityLabel("Вперёд")
                }.font(.system(.footnote, design:.serif)).frame(height:40)
                if !selecting {
                    if meter.map.count > 0 {
                        PageRail(count:meter.map.count, current:currentPage, bookmarks:ticks, paper:paper,
                                 jump:{ i in
                                     guard meter.map.pages.indices.contains(i) else { return }
                                     let position = meter.map.pages[i]
                                     go(position.section,position.fraction)
                                 }, searching:{ seeking = $0 })
                            .padding(.horizontal,16)
                    } else { ProgressView().controlSize(.small).frame(height:37) }
                }
            }.padding(.horizontal,16)
        }
    }

    private var appearance: some View {
        ScrollView {
            ReadingAppearance(isPDF:book.isPDF).padding(20)
        }.frame(width:365,height:book.isPDF ? 415:610).printed(on:paper,shade:shade)
    }

    private var strokeWidth:Double {
        if tool == .highlight {return highWidth}
        return tool == .pencil ? nib*0.68:nib
    }
    private var simpleFooter:some View {
        HStack {
            Text("Стр. \(currentPage+1) / \(max(1,meter.map.count))")
            Spacer()
            if let rate=meter.record.pagesPerMinute(meter.map) {
                Text("\(rate,format:.number.precision(.fractionLength(2))) стр./мин")
            } else {Text("— стр./мин")}
        }.monospacedDigit().foregroundStyle(.secondary).font(.footnote).padding(.horizontal,34)
            .contentShape(Rectangle()).onTapGesture{quiet=false}
    }
    private var layersMenu:some View {
        Menu {
            ForEach(MarkTool.allCases.filter{$0 != .erase && $0 != .capture},id:\.self){type in
                Button {
                    if hidden.contains(type){hidden.remove(type)}else{hidden.insert(type)}
                }label:{Label(type.rawValue,systemImage:hidden.contains(type) ? "eye.slash":"eye")}
            }
            Button("Показать всё"){hidden=[]}
        }label:{Label("Слои пометок",systemImage:"square.3.layers.3d")}
    }
    private func extra(at i:Int)->PadFile? {
        guard meter.map.pages.indices.contains(i) else {return nil}
        let address=meter.map.pages[i]
        return PadStore.shared.pads.first{$0.source==book.id && $0.follows(address,pdf:book.isPDF)}
    }
    private func intercept(_ step:Int)->Bool {
        guard inserted==nil,let pad=extra(at:currentPage+(step<0 ? -1:0)) else{return false}
        backward=step<0;extraIndex=backward ? pad.pages.count-1:0;inserted=pad;return true
    }
    private func newLeaf(){
        pick(nil);selecting=false;answer.close();backward=false
        var item=extra(at:currentPage) ?? PadFile(title:"\(book.title) · стр. \(currentPage+1)",pages:[],source:book.id,section:index,anchor:visible.location)
        item.pages.append(PadPage());extraIndex=item.pages.count-1
        if PadStore.shared.save(item){inserted=item}
    }

    private func toggleBookmark() {
        if let ribbon { marks.save(ribbon,delete:true); return }
        let text: String
        if book.isPDF {
            text = PDFDocument(url: book.pdf)?.page(at: index)?.string ?? ""
        } else { text = (try? String(contentsOf: book.section(index), encoding: .utf8)) ?? "" }
        let start = book.isPDF ? 0 : min(visible.location, (text as NSString).length)
        let quote = (text as NSString).substring(from: start).trimmingCharacters(in: .whitespacesAndNewlines)
        editing = Annotation(section: index, range: NSRange(location: start, length: 1),
                              quote: quote.isEmpty ? "Страница \(index + 1)" : String(quote.prefix(120)),
                              tool: .note, pigment: InkMode.active ? .graphite : pigment, bookmark: true, date: Date(), bookmarkKind:"Вернуться")
    }

    private func go(_ page: Int, _ fraction: Double) {
        guard page >= 0, page < book.count else { return }
        warning = nil
        answer.close()
        offset = min(0.99999, max(0, fraction))
        index = page
        jumpID = UUID()
        leaf = 1
        leafCount = 1
        UserDefaults.standard.set(Double(page) + offset, forKey: book.positionKey)
    }
}

private struct NotesView: View {
    @ObservedObject var notes: Notebook
    @AppStorage("paper") private var paper = Paper.paper
    @State private var savedOnly = false
    @Environment(\.dismiss) private var dismiss
    private var visible: [Note] { notes.entries.filter { !savedOnly || $0.saved } }
    var body: some View {
        NavigationStack {
            VStack {
                Picker("Записи", selection: $savedOnly) {
                    Text("История").tag(false)
                    Text("Сохранённые").tag(true)
                }.pickerStyle(.segmented).padding(.horizontal)
                if visible.isEmpty {
                    ContentUnavailableView(savedOnly ? "Пока нет сохранённых ответов" : "Пока нет вопросов",
                        systemImage: "bookmark", description: Text("Откройте меню «…» над ответом, чтобы сохранить объяснение."))
                } else {
                    List(visible) { note in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(note.text).font(.system(.title3, design: .serif, weight: .semibold)).lineLimit(3)
                                Spacer()
                                Button {
                                    var edited = note
                                    edited.saved.toggle()
                                    notes.update(edited)
                                } label: { InkGlyph(note.saved ? "bookmark.fill" : "bookmark") }
                                .buttonStyle(.borderless)
                            }
                            Text(note.question).font(.subheadline).foregroundStyle(.secondary)
                            Text(note.answer).lineSpacing(4).textSelection(.enabled)
                        }.padding(.vertical, 10).listRowBackground(Color.clear)
                    }.scrollContentBackground(.hidden)
                }
            }.background(PaperStock(paper: paper).ignoresSafeArea()).navigationTitle("Ответы ИИ")
                .toolbar { Button("Готово") { dismiss() } }
        }.printed(on: paper)
    }
}

private struct FocusHeader:View {
    let paper:Paper
    let exit:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var message=true
    var body:some View {
        ZStack{
            if message {
                Text("Режим чтения включён")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal,16).padding(.vertical,8)
                    .background(paper.print.opacity(0.08),in:Capsule())
                    .padding(.horizontal,56)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            HStack{
                Button(action:exit){
                    InkGlyph("arrow.down.right.and.arrow.up.left",size:19)
                        .font(.system(size:18,weight:.medium))
                        .frame(width:44,height:44)
                        .background(paper.print.opacity(0.065),in:Circle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("Выйти из режима чтения")
                Spacer()
            }.padding(.horizontal,10)
        }.task{
            do {try await Task.sleep(for:.milliseconds(1800))} catch{return}
            withAnimation(reduced || InkMode.active ? nil:.easeOut(duration:0.25)){message=false}
        }
    }
}

struct ReadingAppearance:View {
    var isPDF=false
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @AppStorage("warmth") private var warmth = 0.0
    @AppStorage("printColor") private var printColor = InkColor.graphite
    @AppStorage("font") private var typeface = Typeface.georgia
    @AppStorage("size") private var size = 23.0
    @AppStorage("spacing") private var spacing = 7.0
    @AppStorage("letterSpacing") private var tracking = 0.0
    @AppStorage("margin") private var margin = 52.0
    @AppStorage("spread") private var spread = false
    @AppStorage("inlinePictures") private var inlinePictures = true
    @AppStorage("nibWidth") private var nib=2.4
    @AppStorage("highlightWidth") private var highWidth=31.0

    @AppStorage("customPagesV1") private var saved=Data()
    @State private var draft=""
    @State private var naming=false
    @State private var removeName:String?
    @State private var lastChoice=""
    private var custom:[PagePreset] {
        (try? JSONDecoder().decode([PagePreset].self,from:saved)) ?? []
    }
    // Targets are baseline distance divided by type size, not extra TextKit spacing.
    private static let standard:[PagePreset] = {
        func edition(_ name:String,_ face:Typeface,_ size:Double,_ ratio:Double,_ inset:Double)->PagePreset {
            let natural=Double(face.font(size).lineHeight)
            return PagePreset(name:name,face:face.rawValue,size:size,
                              spacing:PagePreset.gap(size:size,ratio:ratio,natural:natural),
                              margin:inset,spread:true)
        }
        return [edition("Карманное издание",.times,18,1.20,32),
                edition("Классический роман",.georgia,22,14.0/11,52),
                edition("Современная проза",.ptSerif,24,16.0/12,62),
                edition("Научное издание",.times,20,1.20,94),
                edition("Крупная печать",.palatino,28,1.43,72),
                PagePreset(name:"OpenDyslexic",face:Typeface.openDyslexic.rawValue,size:21,
                           spacing:4,margin:48,spread:false,tracking:0.6)]
    }()
    private var current:PagePreset {
        PagePreset(name:"",face:typeface.rawValue,size:size,spacing:spacing,margin:margin,spread:spread,
                   paper:paper.rawValue,ink:printColor.rawValue,shade:shade,warmth:warmth,tracking:tracking)
    }
    private var selected:String {
        let options=custom+Self.standard
        let now=current
        return options.first{$0.name==lastChoice && $0.matches(now)}?.name
            ?? options.first{$0.matches(now)}?.name ?? "Свои настройки"
    }
    private func apply(_ value:PagePreset) {
        guard let font=Typeface(rawValue:value.face) else{return}
        typeface=font;size=value.size;spacing=value.spacing;margin=value.margin
        tracking=value.tracking ?? 0
        if value.paper != nil {spread=value.spread}
        if let n=value.shade {shade=n}
        if let n=value.warmth {warmth=n}
        if let p=value.paper,let stock=Paper(rawValue:p) {paper=stock}
        if let c=value.ink,let dye=InkColor(rawValue:c) {printColor=dye}
        lastChoice=value.name
    }
    private var newName:String {draft.trimmingCharacters(in:.whitespacesAndNewlines)}
    private func savePreset(){
        var list=custom,entry=current
        entry.name=newName
        if let i=PagePreset.index(entry.name,in:list){list[i]=entry}
        else {list.append(entry)}
        if let data=try? JSONEncoder().encode(list){saved=data;lastChoice=entry.name}
    }
    private func option(_ value:PagePreset,_ choice:String)->some View {
        Button{apply(value)}label:{
            if value.name==choice {Label(value.name,systemImage:"checkmark")}
            else {Text(value.name)}
            Text("\(value.face) · \(Int(value.size)) · поля \(Int(value.margin))")
        }
    }
    private var presets:some View {
        let choice=selected
        let users=custom
        return VStack(alignment:.leading,spacing:8) {
            HStack {
                Menu{
                    if !users.isEmpty {
                        Section("Мои пресеты"){ForEach(users){value in option(value,choice)}}
                    }
                    Section("Книжные пресеты"){ForEach(Self.standard){value in option(value,choice)}}
                    if !users.isEmpty {
                        Menu("Удалить пресет"){
                            ForEach(users){value in Button(value.name,role:.destructive){removeName=value.name}}
                        }
                    }
                }label:{Label(choice,systemImage:"chevron.up.chevron.down").font(.headline)}
                Spacer()
            }
            HStack{
                Text(typeface.rawValue+" · \(Int(size))").lineLimit(1).minimumScaleFactor(0.7)
                Spacer()
                Button{draft="";naming=true}label:{Label("Сохранить пресет",systemImage:"plus.circle")}
                    .buttonStyle(.borderless)
            }.font(.subheadline)
        }.padding(.vertical,4)
        .alert("Сохранить пресет",isPresented:$naming){
            TextField("Название",text:$draft)
            Button(PagePreset.index(newName,in:users)==nil ? "Сохранить":"Заменить"){savePreset()}
                .disabled(newName.isEmpty || newName.count>48 || PagePreset.index(newName,in:Self.standard) != nil)
            Button("Отмена",role:.cancel){}
        }message:{
            Text("До 48 знаков. Запомню шрифт, размер, интервал, поля, разворот, бумагу, цвет текста и свет. Имена книжных пресетов зарезервированы.")
        }
        .alert("Удалить «\(removeName ?? "")»?",isPresented:Binding(get:{removeName != nil},set:{if !$0 {removeName=nil}}),presenting:removeName){name in
            Button("Удалить",role:.destructive){
                if let data=try? JSONEncoder().encode(custom.filter{$0.name != name}) {saved=data}
            }
            Button("Отмена",role:.cancel){}
        }
    }

    var body:some View {
        VStack(alignment: .leading, spacing: 16) {
            if !isPDF {
                Text("Горизонтально").font(.subheadline.weight(.medium))
                Picker("Горизонтально",selection:$spread){
                    Text("Одна страница").tag(false)
                    Text("Разворот").tag(true)
                }.pickerStyle(.segmented)
                Toggle("Иллюстрации между абзацами",isOn:$inlinePictures)
                presets
                sample
            }
            if !InkMode.active {
            Picker("Тема", selection: $paper) {
                ForEach(Paper.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            }
            HStack {
                InkGlyph("sun.min")
                Slider(value: Binding(get: { 1 - shade }, set: { shade = 1 - $0 }), in: 0.45...1)
                    .accessibilityLabel("Яркость страницы")
                InkGlyph("sun.max")
            }
            HStack {
                Text("Холоднее")
                Slider(value: $warmth, in: -1...1).accessibilityLabel("Оттенок страницы")
                Text("Теплее")
            }.font(.footnote)
            Hairline()
            if isPDF {
                Text("Для увеличения страницы, таблицы или рисунка разведите два пальца в режиме чтения.")
            } else {
                Picker("Шрифт", selection: $typeface) {
                    ForEach(Typeface.allCases, id: \.self) { item in
                        Text(item.rawValue).font(Font(item.font(18))).tag(item)
                    }
                }.pickerStyle(.menu)
                DyePicker(title: "Цвет текста книги", selected: $printColor)
                HStack { Text("Кегль \(Int(size))"); Slider(value: $size, in: 15...36, step: 1) }
                HStack { Text("Интервал +\(spacing,format:.number.precision(.fractionLength(0...1)))"); Slider(value: $spacing, in: 0...16, step: 0.5) }
                HStack {
                    Text("Между буквами +\(tracking,format:.number.precision(.fractionLength(1)))")
                    Slider(value:$tracking,in:0...3,step:0.2).accessibilityLabel("Межбуквенный интервал")
                }
                HStack { Text("Поля \(Int(margin))"); Slider(value: $margin, in: 14...104, step: 2) }
            }
            InkLook()
            HStack {Text("Перо");Slider(value:$nib,in:0.6...10)}
            HStack {Text("Маркер");Slider(value:$highWidth,in:8...65)}
            if !InkMode.active { Button("Вернуть обычный вид") {
                shade = 0; warmth = 0; paper = .paper; typeface = .georgia
                printColor = .graphite; size = 23; spacing = 7; tracking = 0; margin = 52; spread = false
            }.buttonStyle(.borderless) }
        }
    }

    private var sample:some View {
        GeometryReader { area in
            let inset=min(area.size.width*0.16,CGFloat(margin)*0.46)
            HStack(spacing:0){
                passage("На рассвете море отступило. На песке остались тонкие нити водорослей.",inset)
                if spread {
                    Rectangle().fill(paper.print.opacity(0.18)).frame(width:1)
                    passage("За дюнами показался парус. Ветер перелистнул страницу.",inset)
                }
            }.background(PaperStock(paper:paper))
        }.frame(height:164)
            .clipShape(RoundedRectangle(cornerRadius:8))
            .overlay(RoundedRectangle(cornerRadius:8).stroke(paper.print.opacity(0.18)))
            .accessibilityLabel("Пример страницы")
    }
    private func passage(_ words:String,_ inset:CGFloat)->some View {
        Text(words).font(Font(typeface.font(size))).tracking(tracking).lineSpacing(spacing)
            .foregroundStyle(Color(uiColor:printColor.printed(on:paper)))
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .padding(.horizontal,inset).padding(.vertical,14)
    }
}
