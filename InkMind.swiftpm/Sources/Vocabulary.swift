import SwiftUI

struct WordCard: Identifiable, Codable {
    let id: String
    let word: String
    let meaning: String
    let source: String
    let bookID: UUID
    let date: Date
    var known = false
    var part: String?
}

@MainActor
final class Vocabulary: ObservableObject {
    static let shared = Vocabulary()
    @Published private(set) var cards: [WordCard] = []
    @Published var error: String?
    private let file = URL.applicationSupportDirectory.appendingPathComponent("InkMind/words.json")
    private var writable = true

    private init(){ reload() }
    func reload() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { cards = try JSONDecoder().decode([WordCard].self, from: Data(contentsOf: file)) }
        catch { writable = false; self.error = "Словарь не удалось прочитать. Исходный файл сохранён." }
    }

    private func save(_ items: [WordCard]) {
        guard writable else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: file, options: [.atomic, .completeFileProtection])
            cards = items
        } catch { self.error = "Не удалось записать словарь. " + error.localizedDescription }
    }

    private static func card(_ note: Note, _ book: Book) -> WordCard? {
        let term = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, term.count <= 80, !term.contains(where: { $0.isWhitespace }),
              [ReadingAction.explain, .meaning, .translate].contains(where: { $0.rawValue == note.question }) else { return nil }
        return WordCard(id: book.id.uuidString + "|" + term.lowercased(),
                        word: term, meaning: note.answer, source: book.title, bookID: book.id, date: note.date)
    }

    func collect(_ note: Note, book: Book) {
        guard let card = Self.card(note, book), !cards.contains(where: { $0.id == card.id }) else { return }
        save([card] + cards)
    }

    func importHistory(_ books: [Book]) async {
        let key = "didImportWordsV3"
        guard writable, !UserDefaults.standard.bool(forKey: key) else { return }
        let history = await Task.detached(priority: .utility) {
            books.compactMap { book -> (Book, [Note])? in
                guard let data = try? Data(contentsOf: book.notesURL),
                      let notes = try? JSONDecoder().decode([Note].self, from: data) else { return nil }
                return (book, notes)
            }
        }.value
        var seen = Set(cards.map(\.id)), list = cards
        for (book, notes) in history {
            for note in notes {
                if let card = Self.card(note, book), seen.insert(card.id).inserted { list.append(card) }
            }
        }
        if list.count != cards.count { save(list.sorted { $0.date > $1.date }) }
        if error == nil { UserDefaults.standard.set(true, forKey: key) }
    }
    func setPart(_ selection:String,for card:WordCard) {
        var list = cards
        guard let i=list.firstIndex(where:{$0.id==card.id}) else {return}
        list[i].part=selection == "auto" ? nil:selection
        save(list)
    }
    func remove(_ card: WordCard) { save(cards.filter { $0.id != card.id }) }
    func toggle(_ card: WordCard) {
        var list = cards
        guard let i = list.firstIndex(where: { $0.id == card.id }) else { return }
        list[i].known.toggle()
        save(list)
    }
}

struct DictionaryView: View {
    var embedded = false
    @ObservedObject private var words = Vocabulary.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @State private var query = ""
    @State private var learning = false
    @State private var study: StudySession?
    @State private var opened: WordCard?
    @State private var deleting: WordCard?
    private var visible: [WordCard] {
        words.cards.filter { card in
            (!learning || !card.known) && (query.isEmpty ||
                (card.word + " " + card.source).localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack {
                    Text("Выучено \(words.cards.filter(\.known).count) из \(words.cards.count)")
                        .font(.subheadline.monospacedDigit())
                    Spacer()
                    Toggle("Только новые", isOn: $learning).fixedSize()
                }
                HStack(spacing: 20) {
                    Button { study = StudySession(cards: visible, quiz: false) } label: {
                        Label("Повторить", systemImage: "rectangle.stack")
                    }.disabled(visible.isEmpty)
                    Button { study = StudySession(cards: visible, quiz: true) } label: {
                        Label("Викторина", systemImage: "questionmark.circle")
                    }.disabled(Set(visible.map { $0.word.lowercased() }).count < 3)
                }.buttonStyle(.bordered)
                if visible.isEmpty {
                    ContentUnavailableView("Здесь будут ваши слова", systemImage: "text.book.closed",
                        description: Text("Обведите одно слово в режиме ИИ. После объяснения оно появится в словаре."))
                } else {
                    if Set(visible.map { $0.word.lowercased() }).count < 3 {
                        Text("Для викторины нужны три разных слова.").font(.caption).foregroundStyle(.secondary)
                    }
                    ScrollView {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:286, maximum:530),spacing:21,alignment:.top)],spacing:19) {
                            ForEach(visible) { card in
                                VStack(spacing:2) {
                                    Button { opened=card } label: { WordPoster(card:card) }
                                        .buttonStyle(.plain)
                                    HStack(spacing:8) {
                                        Button { words.toggle(card) } label: {
                                            Image(systemName:card.known ? "checkmark.circle.fill":"circle")
                                                .frame(width:40,height:44)
                                        }.accessibilityLabel(card.known ? "Повторить позже":"Уже знаю")
                                        Text(card.source).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                                        Spacer(minLength:0)
                                        Menu {
                                            Button("Открыть карточку") { opened=card }
                                            Button("Удалить",role:.destructive) { deleting=card }
                                        } label: { Image(systemName:"ellipsis").frame(width:40,height:44) }
                                        .accessibilityLabel("Действия со словом")
                                    }
                                }
                            }
                        }.padding(.horizontal,4).padding(.vertical,8)
                    }
                }
                if let error = words.error { Text(error).font(.footnote) }
            }.padding(.horizontal, 22)
                .background(PaperStock(paper: paper).ignoresSafeArea())
                .navigationTitle("Мой словарь")
                .searchable(text: $query, prompt: "Слово или книга")
                .toolbar { if !embedded { Button("Готово") { dismiss() } } }
        }.printed(on: paper, shade: shade)
            .sheet(item: $study) { StudyView(session: $0) }
            .sheet(item: $opened) { WordDetail(id:$0.id) }
            .alert("Удалить слово из словаря?", isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting=nil}}),presenting:deleting) { card in
                Button("Удалить",role:.destructive) {words.remove(card)}
                Button("Отмена",role:.cancel){}
            } message: { card in Text(card.word) }
    }
}


private struct WordPoster: View {
    let card: WordCard
    var full = false
    var revealed = true
    @AppStorage("paper") private var paper = Paper.paper
    private var dark: Bool { paper == .night && !InkMode.active }
    private var ink: Color { dark ? paper.print : Color(white:0.065) }
    private var ground: Color {
        if dark { return Color(white:0.16) }
        if InkMode.active { return paper.color }
        return Color(red:0.985,green:0.973,blue:0.945)
    }
    private var explanation: Text {
        let item = DefinitionText(word:card.word, meaning:card.meaning, custom:card.part)
        let tag = item.label.isEmpty ? "" : "(\(item.label)) "
        return Text(verbatim:tag).font(.custom("Georgia-BoldItalic",size:full ? 22:16))
             + Text(verbatim:item.body).font(.system(size:full ? 22:16,design:.rounded))
    }
    var body: some View {
        VStack(alignment:.leading,spacing:full ? 18:12) {
            Text(verbatim:card.word)
                .font(.custom("Georgia-Bold",size:full ? 74:46))
                .tracking(full ? -2:-1.2)
                .lineLimit(full ? nil:2).minimumScaleFactor(0.47)
                .fixedSize(horizontal:false,vertical:true)
            if revealed {
                explanation.lineSpacing(full ? 4:2).lineLimit(full ? nil:5)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }
        .multilineTextAlignment(.leading).foregroundStyle(ink)
        .padding(.horizontal,full ? 32:22).padding(.vertical,full ? 44:34)
        .frame(maxWidth:.infinity,minHeight:full ? 425:272,alignment:.leading)
        .background {
            ground.overlay {
                if let grain=PaperStock.tile {
                    Image(decorative:grain,scale:1.55,orientation:.up).resizable(resizingMode:.tile)
                        .opacity(dark ? 0.045:0.085)
                }
            }
        }
        .overlay { Rectangle().strokeBorder(ink.opacity(0.9),lineWidth:1).padding(full ? 9:6) }
        .shadow(color:.black.opacity(dark || InkMode.active ? 0:0.09),radius:3,y:2)
    }
}

private struct WordDetail: View {
    let id: String
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @ObservedObject private var words = Vocabulary.shared
    var body: some View {
        NavigationStack {
            ScrollView {
                if let card=words.cards.first(where:{$0.id == id}) {
                    VStack(alignment:.leading,spacing:19) {
                        WordPoster(card:card,full:true).textSelection(.enabled)
                        Label(card.source,systemImage:"book.closed").font(.subheadline)
                        Picker("Часть речи",selection:Binding(get:{card.part ?? "auto"},set:{words.setPart($0,for:card)})) {
                            Text("Из пояснения").tag("auto")
                            Text("Без подписи").tag("")
                            ForEach(DefinitionText.parts.indices,id:\.self) { i in
                                Text(DefinitionText.parts[i].1.capitalized).tag(DefinitionText.parts[i].0)
                            }
                        }.pickerStyle(.menu)
                        Button(card.known ? "Повторить позже":"Уже знаю") { words.toggle(card) }
                            .buttonStyle(.bordered)
                        if let error=words.error {Text(error).font(.footnote)}
                    }.padding(24)
                }
            }.navigationTitle("Словарь").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Готово") {dismiss()} }
                .background(PaperStock(paper:paper).ignoresSafeArea())
        }.printed(on:paper)
    }
}

private struct StudySession: Identifiable {
    let id = UUID()
    let cards: [WordCard]
    let quiz: Bool
    var choices: [[WordCard]] = []
    init(cards: [WordCard], quiz: Bool) {
        self.quiz = quiz
        self.cards = Array(cards.shuffled().prefix(quiz ? 10 : 30))
        if quiz {
            for card in self.cards {
                var seen = Set([card.word.lowercased()])
                var row = [card]
                for item in cards.shuffled() where seen.insert(item.word.lowercased()).inserted {
                    row.append(item)
                    if row.count == 3 { break }
                }
                choices.append(row.shuffled())
            }
        }
    }
}

private struct StudyView: View {
    let session: StudySession
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @ObservedObject private var words = Vocabulary.shared
    @State private var n = 0
    @State private var revealed = false
    @State private var choice: String?
    @State private var score = 0

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(session.quiz ? "Викторина" : "Карточки").font(.headline)
                Spacer()
                Button("Закрыть") { dismiss() }
            }
            Hairline()
            if session.cards.indices.contains(n) {
                let card = session.cards[n]
                Text("\(n + 1) / \(session.cards.count)").monospacedDigit().foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 22) {
                        if session.quiz {
                            Text(card.meaning.replacingOccurrences(of: card.word, with: "____", options: .caseInsensitive))
                                .font(.system(.title3, design: .serif)).lineSpacing(6)
                            ForEach(session.choices[n]) { item in
                                Button {
                                    guard choice == nil else { return }
                                    choice = item.id
                                    if item.id == card.id { score += 1 }
                                } label: {
                                    HStack {
                                        Text(item.word)
                                        Spacer()
                                        if choice != nil && item.id == card.id { Image(systemName: "checkmark") }
                                        else if choice == item.id { Image(systemName: "xmark") }
                                    }.padding().background(paper.print.opacity(0.06))
                                }.buttonStyle(.plain)
                            }
                            if let choice {
                                Text(choice == card.id ? "Верно" : "Правильный ответ — \(card.word)")
                                    .font(.headline)
                            }
                        } else {
                            WordPoster(card:card,full:true,revealed:revealed)
                            Text(card.source).foregroundStyle(.secondary)
                            if !revealed { Button("Открыть значение") { revealed = true }.buttonStyle(.bordered) }
                        }
                    }.padding(.horizontal, 12)
                }
                if choice != nil || revealed {
                    Button(words.cards.first(where: { $0.id == card.id })?.known == true ? "Повторить позже" : "Уже знаю") {
                        words.toggle(card)
                    }
                    Button("Дальше") { choice = nil; revealed = false; n += 1 }.buttonStyle(.bordered)
                }
            } else {
                Spacer()
                Text(session.quiz ? "Верно \(score) из \(session.cards.count)" : "Повторение завершено")
                    .font(.system(.largeTitle, design: .serif))
                Spacer()
                Button("Готово") { dismiss() }.buttonStyle(.bordered)
            }
        }.padding(28).printed(on: paper)
    }
}
