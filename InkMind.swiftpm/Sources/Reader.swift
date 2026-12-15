import SwiftUI
import PDFKit

struct Reader: View {
    let book: Book
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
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
    @AppStorage("margin") private var margin = 52.0
    @AppStorage("spread") private var spread = true
    @AppStorage("inkAnimation") private var animation = true
    @AppStorage("pigment") private var pigment = Pigment.graphite
    @State private var index: Int
    @State private var offset: Double
    @State private var leaf = 1
    @State private var leafCount = 1
    @State private var visible = NSRange(location: 0, length: 1)
    @State private var game: DrawnBoard?
    @State private var figure = ""
    @State private var jumpID = UUID()
    @State private var selecting = false
    @State private var tool: MarkTool?
    @State private var editing: Annotation?
    @State private var quiet = false
    @State private var showAppearance = false
    @State private var showSettings = false
    @State private var showNotes = false
    @State private var navigation: NavTab?
    @State private var warning: String?
    @State private var followUp = false
    @State private var draft = ""
    @State private var skip = false

    init(book: Book) {
        self.book = book
        _notes = StateObject(wrappedValue: Notebook(book: book))
        _marks = StateObject(wrappedValue: Marks(book))
        let page = min(book.count - 1, Int(book.position))
        _index = State(initialValue: page)
        _offset = State(initialValue: book.position - Double(page))
    }

    private var style: Typography {
        Typography(paper: paper, typeface: typeface, printColor: printColor, size: size, spacing: spacing, margin: margin)
    }

    private var ribbon: Annotation? {
        marks.items.first { $0.bookmark == true && $0.section == index &&
            (book.isPDF || NSLocationInRange($0.range.location, visible)) }
    }

    private var page: some View {
        let id = jumpID
        return PageSurface(book: book, index: index, initialOffset: offset, style: style, spread: spread,
            selecting: selecting, circle: circle, tool: tool, pigment: pigment,
            marks: marks.items.filter { $0.section == index && $0.bookmark != true },
            onMark: { mark, erase in
                warning = nil
                if !erase && mark.tool == .note { editing = mark }
                else { marks.save(mark, delete: erase) }
            }, onGame: { grid in
                for item in marks.items where grid.ids.contains(item.id) { marks.save(item, delete: true) }
                game = grid
            }, onFigure: { title in
                figure = title
                navigation = .figures
            }, turns: turns, passage: answer.error == nil ? answer.passage : nil,
            requestID: answer.requestID, reply: answer.reply, animated: animation && !reduceMotion && !voiceOver && !skip,
            script: animation && !voiceOver, onSelection: { passage in
                warning = nil
                skip = false
                answer.select(passage)
            }, onError: { warning = $0 }, onPlace: { page, count, value, range in
                guard jumpID == id else { return }
                leaf = page
                leafCount = count
                visible = range
                offset = value
                UserDefaults.standard.set(Double(index) + value, forKey: book.positionKey)
            }, onTurn: { go(index + $0, $0 < 0 && !book.isPDF ? 0.99999 : 0) },
            onCenter: { quiet.toggle() }, onRestore: { answer.close() })
            .id(id)
    }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 52).opacity(quiet ? 0 : 1).allowsHitTesting(!quiet)
            page
            footer.frame(minHeight: 50).opacity(quiet ? 0 : 1).allowsHitTesting(!quiet)
        }
        .overlay {
            if let game {
                PaperGame(grid: game) { self.game = nil }
                    .transition(.opacity)
                    .padding(.top, 52).padding(.bottom, 50)
                    .background(PaperStock(paper: paper))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.62), value: game != nil)
        .printed(on: paper, shade: shade)
        .statusBarHidden(quiet)
        #if INK_CHECK && targetEnvironment(simulator)
        .task {
            try? await Task.sleep(for: .seconds(1))
            selecting = true
            if let passage = SimulatorCheck.sample(book) { answer.sample(passage) }
        }
        #else
        .task(id: answer.requestID) { await answer.fetch(notes) }
        #endif
        .sheet(isPresented: $showNotes) { NotesView(notes: notes) }
        .sheet(isPresented: $showSettings) {
            AISettings { if answer.error != nil { answer.retry() } }
        }
        .sheet(item: $editing) { mark in MarkEditor(mark: mark) { marks.save($0) } }
        .sheet(item: $navigation, onDismiss: { figure = "" }) { tab in
            BookNavigation(book: book, index: index, visible: visible, marks: marks, tab: tab, figure: figure, jump: go)
        }
        .alert("Уточнить", isPresented: $followUp) {
            TextField("Ваш вопрос", text: $draft)
            Button("Спросить") { answer.followUp(draft); draft = "" }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Записи", isPresented: Binding(get: { notes.error != nil || marks.error != nil },
            set: { if !$0 { notes.error = nil; marks.error = nil } })) {
            Button("Закрыть") {}
        } message: { Text(marks.error ?? notes.error ?? "") }
    }

    private var header: some View {
        HStack(spacing: 2) {
            Button { dismiss() } label: { symbol("chevron.backward") }.accessibilityLabel("Библиотека")
            Button { navigation = .contents } label: { symbol("list.bullet") }.accessibilityLabel("Оглавление и поиск")
            Text(book.title).font(.system(.subheadline, design: .serif)).lineLimit(1)
                .frame(maxWidth: .infinity).foregroundStyle(.secondary)
            Button { toggleBookmark() } label: {
                symbol(ribbon == nil ? "bookmark" : "bookmark.fill")
                    .foregroundStyle(Color(uiColor: (ribbon?.pigment ?? .graphite).color(paper == .night)))
            }.accessibilityLabel(ribbon == nil ? "Добавить закладку" : "Изменить закладку")
            Button {
                answer.close()
                selecting = false
                warning = nil
                tool = tool == nil ? .pencil : nil
            } label: { symbol(tool == nil ? "pencil" : "pencil.circle.fill") }.accessibilityLabel("Пометки")
            Button {
                tool = nil
                warning = nil
                if answer.passage != nil { answer.close() }
                else { selecting.toggle() }
            } label: {
                Text(answer.passage == nil ? "ИИ" : "К тексту")
                    .font(.system(.subheadline, design: .serif, weight: .semibold))
                    .padding(.horizontal, 8).frame(minWidth: 42, minHeight: 34)
                    .foregroundStyle(selecting ? paper.color : paper.print)
                    .background(selecting ? paper.print : .clear, in: RoundedRectangle(cornerRadius: 5))
            }.accessibilityLabel(answer.passage != nil ? "Вернуть текст" : "Обводка для ИИ")
            Button { showAppearance = true } label: {
                Text("Aa").font(.system(.title3, design: .serif)).frame(width: 44, height: 44)
            }.accessibilityLabel("Шрифт и свет")
                .popover(isPresented: $showAppearance) { appearance }
            menu
        }.padding(.horizontal, 10)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.body).frame(width: 40, height: 44)
    }

    private var menu: some View {
        Menu {
            if answer.passage != nil {
                if let item = notes.entries.first(where: { $0.id == answer.noteID }) {
                    Button(item.saved ? "Убрать из словаря" : "Сохранить в словарь") {
                        var edited = item
                        edited.saved.toggle()
                        notes.update(edited)
                    }
                    Button("Уточнить") { followUp = true }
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
            Button { navigation = .entities } label: { Label("X-Ray", systemImage: "person.text.rectangle") }
            Button { navigation = .marks } label: { Label("Закладки и пометки", systemImage: "bookmark") }
            if !book.isPDF {
                Button { navigation = .figures } label: { Label("Рисунки и таблицы", systemImage: "photo") }
            }
            Button { showNotes = true } label: { Label("История ИИ и словарь", systemImage: "text.book.closed") }
            Button { showSettings = true } label: { Label("Настройки ИИ", systemImage: "gearshape") }
        } label: { symbol("ellipsis") }.accessibilityLabel("Меню книги")
    }

    @ViewBuilder private var footer: some View {
        if let message = answer.error {
            HStack {
                Text(message).font(.footnote)
                Button("Настроить") { showSettings = true }
                Button("Повторить") { answer.retry() }
            }.padding(.horizontal)
        } else if answer.passage != nil {
            FolioMark().opacity(0.65)
        } else if let tool {
            HStack(spacing: 5) {
                ForEach(MarkTool.allCases, id: \.self) { mode in
                    Button { self.tool = mode; warning = nil } label: {
                        symbol(mode.symbol).background(mode == tool ? paper.print.opacity(0.14) : .clear, in: Circle())
                    }.accessibilityLabel(mode.rawValue)
                }
                Menu {
                    Picker("Цвет", selection: $pigment) {
                        ForEach(Pigment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Circle().fill(Color(uiColor: pigment.color(paper == .night))).frame(width: 20, height: 20).padding(10)
                }
                Text(warning ?? tool.rawValue).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                Button("Готово") { self.tool = nil; warning = nil }.padding(.horizontal, 6)
            }
        } else {
            HStack {
                Button { turns.turn(-1) } label: { symbol("chevron.left") }
                    .disabled(index == 0 && leaf == 1).accessibilityLabel("Назад")
                Spacer()
                if selecting {
                    Text(warning ?? "Обведите слово или фразу пальцем").multilineTextAlignment(.center)
                } else {
                    Button { navigation = .contents } label: {
                        HStack(spacing: 12) {
                            if !book.isPDF && leafCount > 1 { Text("\(leaf) / \(leafCount)"); FolioMark() }
                            Text("\(book.isPDF ? "Стр." : "Часть") \(index + 1) из \(book.count)")
                        }.frame(minHeight: 42)
                    }
                }
                Spacer()
                Button { turns.turn(1) } label: { symbol("chevron.right") }
                    .disabled(index + 1 >= book.count && leaf >= leafCount).accessibilityLabel("Вперёд")
            }.font(.system(.footnote, design: .serif)).foregroundStyle(.secondary).padding(.horizontal, 18)
        }
    }

    private var appearance: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Страница").font(.system(.title2, design: .serif))
                Picker("Тема", selection: $paper) {
                    ForEach(Paper.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                HStack {
                    Image(systemName: "sun.min")
                    Slider(value: Binding(get: { 1 - shade }, set: { shade = 1 - $0 }), in: 0.45...1)
                        .accessibilityLabel("Яркость страницы")
                    Image(systemName: "sun.max")
                }
                HStack {
                    Text("Холоднее")
                    Slider(value: $warmth, in: -1...1).accessibilityLabel("Оттенок страницы")
                    Text("Теплее")
                }.font(.footnote)
                Hairline()
                if book.isPDF {
                    Text("Для увеличения страницы, таблицы или рисунка разведите два пальца в режиме чтения.")
                } else {
                    Picker("Шрифт", selection: $typeface) {
                        ForEach(Typeface.allCases, id: \.self) { item in
                            Text(item.rawValue).font(Font(item.font(18))).tag(item)
                        }
                    }.pickerStyle(.menu)
                    DyePicker(title: "Цвет текста книги", selected: $printColor)
                    Text("На рассвете море отступило.").foregroundStyle(Color(uiColor: printColor.printed(on: paper))).font(Font(typeface.font(size))).lineLimit(2)
                    HStack { Text("Кегль \(Int(size))"); Slider(value: $size, in: 15...36, step: 1) }
                    HStack { Text("Интервал"); Slider(value: $spacing, in: 1...16, step: 1) }
                    HStack { Text("Поля"); Slider(value: $margin, in: 14...104, step: 2) }
                    Toggle("Разворот в альбомном режиме", isOn: $spread).font(.subheadline)
                }
                Button("Вернуть обычный вид") {
                    shade = 0; warmth = 0; paper = .paper; typeface = .georgia
                    printColor = .graphite; size = 23; spacing = 7; margin = 52; spread = true
                }
            }.padding(20)
        }.frame(width: 365, height: book.isPDF ? 320 : 550).printed(on: paper, shade: shade)
    }

    private func toggleBookmark() {
        if let ribbon { editing = ribbon; return }
        let text: String
        if book.isPDF {
            text = PDFDocument(url: book.pdf)?.page(at: index)?.string ?? ""
        } else { text = (try? String(contentsOf: book.section(index), encoding: .utf8)) ?? "" }
        let start = book.isPDF ? 0 : min(visible.location, (text as NSString).length)
        let quote = (text as NSString).substring(from: start).trimmingCharacters(in: .whitespacesAndNewlines)
        marks.save(Annotation(section: index, range: NSRange(location: start, length: 1),
                              quote: quote.isEmpty ? "Страница \(index + 1)" : String(quote.prefix(120)),
                              tool: .note, pigment: pigment, bookmark: true, date: Date()))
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
                    Text("Словарь").tag(true)
                }.pickerStyle(.segmented).padding(.horizontal)
                if visible.isEmpty {
                    ContentUnavailableView(savedOnly ? "Словарь пуст" : "Пока нет вопросов",
                        systemImage: "bookmark", description: Text("Нажмите на закладку в окне ответа, чтобы сохранить объяснение."))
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
                                } label: { Image(systemName: note.saved ? "bookmark.fill" : "bookmark") }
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
