import SwiftUI

struct Reader: View {
    let book: Book
    @Environment(\.dismiss) private var dismiss
    @StateObject private var notes: Notebook
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("font") private var typeface = Typeface.georgia
    @AppStorage("size") private var size = 23.0
    @AppStorage("spacing") private var spacing = 7.0
    @AppStorage("margin") private var margin = 52.0

    @State private var index: Int
    @State private var offset: Double
    @State private var selecting = false
    @State private var popup: Passage?
    @State private var above = false
    @State private var showAppearance = false
    @State private var showSettings = false
    @State private var showNotes = false
    @State private var warning: String?
    @State private var scrubbing: Double = 0

    init(book: Book) {
        self.book = book
        _notes = StateObject(wrappedValue: Notebook(book: book))
        let page = min(book.count - 1, Int(book.position))
        _index = State(initialValue: page)
        _offset = State(initialValue: book.position - Double(page))
        _scrubbing = State(initialValue: Double(page))
    }

    private var style: Typography {
        Typography(paper: paper, typeface: typeface, size: size, spacing: spacing, margin: margin)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            GeometryReader { proxy in
                ZStack(alignment: above ? .top : .bottom) {
                    PageSurface(book: book, index: index, initialOffset: offset, style: style, selecting: selecting,
                                onSelection: { passage, top in
                                    warning = nil
                                    above = top
                                    popup = passage
                                }, onError: { warning = $0 }, onScroll: { value in
                                    UserDefaults.standard.set(Double(index) + value, forKey: book.positionKey)
                                }, onTurn: { go(index + $0) })
                    if let passage = popup {
                        Color.black.opacity(0.06).onTapGesture { popup = nil }
                        ExplainPanel(passage: passage, notebook: notes) { popup = nil }
                            .frame(maxWidth: 530)
                            .frame(height: min(390, max(240, proxy.size.height * 0.62)))
                            .padding(12)
                            .id(passage.id)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }
                }
                .animation(.easeOut(duration: 0.18), value: popup?.id)
            }
            Divider()
            if selecting && popup == nil {
                Text(warning ?? "Обведите слово, подчеркните фразу или дважды коснитесь слова")
                    .font(.footnote).foregroundStyle(warning == nil ? Color.secondary : Color.orange)
                    .multilineTextAlignment(.center).padding(.horizontal).padding(.top, 8)
            }
            HStack(spacing: 14) {
                Button { go(index - 1) } label: { Image(systemName: "chevron.left").frame(width: 38, height: 42) }
                    .disabled(index == 0).accessibilityLabel("Назад")
                if book.count > 1 {
                    Slider(value: $scrubbing, in: 0...Double(max(1, book.count - 1)), step: 1) { editing in
                        if !editing { go(Int(scrubbing)) }
                    }.accessibilityLabel(book.isPDF ? "Страница" : "Часть книги")
                } else { Spacer() }
                Text("\(book.isPDF ? "Стр." : "Часть") \(Int(scrubbing) + 1) из \(book.count)")
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                Button { go(index + 1) } label: { Image(systemName: "chevron.right").frame(width: 38, height: 42) }
                    .disabled(index + 1 >= book.count).accessibilityLabel("Вперёд")
            }.padding(.horizontal, 16).padding(.vertical, 4)
        }
        .background(Color(uiColor: paper.background).ignoresSafeArea())
        .preferredColorScheme(paper == .night ? .dark : .light)
        .sheet(isPresented: $showNotes) { NotesView(notes: notes) }
        .sheet(isPresented: $showSettings) { AISettings() }
        .alert("История", isPresented: Binding(get: { notes.error != nil }, set: { if !$0 { notes.error = nil } })) {
            Button("Закрыть") { notes.error = nil }
        } message: { Text(notes.error ?? "") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.backward").frame(width: 32, height: 42)
            }.accessibilityLabel("К библиотеке")
            if UIDevice.current.userInterfaceIdiom == .pad {
                Text(book.title).font(.system(.headline, design: .serif)).lineLimit(1)
            }
            Spacer(minLength: 0)
            Picker("Режим", selection: $selecting) {
                Text("Чтение").tag(false)
                Text("✧ ИИ").tag(true)
            }.pickerStyle(.segmented).frame(width: 160)
                .onChange(of: selecting) { _, _ in popup = nil; warning = nil }
            Button { showAppearance = true } label: {
                Text("Aa").font(.system(.title3, design: .serif)).frame(minWidth: 38, minHeight: 40)
            }
            .accessibilityLabel("Оформление")
            .popover(isPresented: $showAppearance) { appearance }
            Menu {
                Button { showNotes = true } label: { Label("История и словарь", systemImage: "bookmark") }
                Button { showSettings = true } label: { Label("Настройки ИИ", systemImage: "sparkles") }
            } label: { Image(systemName: "ellipsis.circle").font(.title3).frame(width: 36, height: 44) }
            .accessibilityLabel("Меню книги")
        }.padding(.horizontal, 14).padding(.vertical, 6)
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Оформление").font(.headline)
            Picker("Тема", selection: $paper) {
                ForEach(Paper.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if book.isPDF {
                Text("PDF сохраняет цвет и размер оригинала. Масштабируйте страницу двумя пальцами в режиме чтения.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Picker("Шрифт", selection: $typeface) {
                    ForEach(Typeface.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                HStack { Text("Кегль \(Int(size))"); Slider(value: $size, in: 15...36, step: 1) }
                HStack { Text("Интервал"); Slider(value: $spacing, in: 1...16, step: 1) }
                HStack { Text("Поля"); Slider(value: $margin, in: 14...104, step: 2) }
            }
        }.padding(24).frame(width: 360)
    }

    private func go(_ page: Int) {
        guard page >= 0, page < book.count, page != index else { return }
        warning = nil
        popup = nil
        offset = 0
        index = page
        scrubbing = Double(page)
        UserDefaults.standard.set(Double(page), forKey: book.positionKey)
    }
}

private struct NotesView: View {
    @ObservedObject var notes: Notebook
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
                        }.padding(.vertical, 10)
                    }
                }
            }.navigationTitle("Заметки к книге")
                .toolbar { Button("Готово") { dismiss() } }
        }
    }
}
