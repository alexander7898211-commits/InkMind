import SwiftUI
import UniformTypeIdentifiers

extension Color {
    static let jade = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.41, green: 0.83, blue: 0.71, alpha: 1)
            : UIColor(red: 0.065, green: 0.37, blue: 0.325, alpha: 1)
    })
}

@main
struct InkMindApp: App {
    @StateObject private var library = Library()
    var body: some Scene {
        WindowGroup {
            Shelf(library: library)
                .tint(.jade)
                .environment(\.locale, Locale(identifier: "ru_RU"))
        }
    }
}

private struct Shelf: View {
    @ObservedObject var library: Library
    @State private var reader: Book?
    @State private var deleting: Book?
    @State private var importing = false
    @State private var settings = false
    @State private var query = ""
    @State private var revision = UUID()
    private var filtered: [Book] {
        library.books.filter { query.isEmpty || ($0.title + " " + $0.author).localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if query.isEmpty, let book = library.books.first {
                        featured(book)
                    }
                    if filtered.isEmpty {
                        ContentUnavailableView(query.isEmpty ? "Пока нет книг" : "Ничего не найдено",
                                               systemImage: "books.vertical",
                                               description: Text("Добавьте EPUB, FB2, PDF или TXT из приложения «Файлы»."))
                    } else {
                        HStack(alignment: .firstTextBaseline) {
                            Text(query.isEmpty ? "Мои книги" : "Результаты")
                                .font(.system(.title2, design: .serif, weight: .semibold))
                            Text("\(filtered.count)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 146, maximum: 204), spacing: 30, alignment: .top)],
                                  alignment: .leading, spacing: 32) {
                            ForEach(filtered) { book in
                                Button { open(book) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Cover(book: book).aspectRatio(0.7, contentMode: .fit).padding(.bottom, 8)
                                        Text(book.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                                        Text(book.author.isEmpty ? book.format : book.author).font(.caption)
                                            .foregroundStyle(.secondary).lineLimit(1)
                                        if book.lastRead != nil {
                                            ProgressView(value: book.position / Double(book.count))
                                                .id(revision).tint(.jade)
                                        }
                                    }
                                }.buttonStyle(.plain)
                                    .contextMenu {
                                        Button("Удалить из библиотеки", role: .destructive) { deleting = book }
                                    }
                            }
                        }
                    }
                }
                .frame(maxWidth: 1050, alignment: .leading)
                .padding(.horizontal, 28).padding(.vertical, 22)
            }
            .navigationTitle("InkMind")
            .searchable(text: $query, prompt: "Название или автор")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { settings = true } label: { Label("Настройки ИИ", systemImage: "gearshape") }
                    Button { importing = true } label: { Label("Добавить книгу", systemImage: "plus") }
                        .disabled(library.importing)
                }
            }
            .overlay {
                if library.importing {
                    ProgressView("Добавляю книгу…").padding(26)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            }
        }
        .sheet(isPresented: $settings) { AISettings() }
        .fullScreenCover(item: $reader, onDismiss: { revision = UUID() }) { book in
            Reader(book: book).tint(.jade)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): Task { await library.add(url) }
            case .failure(let error): library.error = error.localizedDescription
            }
        }
        .alert("Не удалось выполнить действие", isPresented: Binding(get: { library.error != nil },
            set: { if !$0 { library.error = nil } })) {
            Button("Закрыть") { library.error = nil }
        } message: { Text(library.error ?? "") }
        .confirmationDialog("Удалить книгу и её историю с iPad?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { book in
            Button("Удалить «\(book.title)»", role: .destructive) { library.remove(book) }
            Button("Отмена", role: .cancel) {}
        }
    }

    private func open(_ book: Book) {
        library.opened(book)
        reader = book
    }

    private func featured(_ book: Book) -> some View {
        HStack(spacing: 24) {
            Cover(book: book).frame(width: 108, height: 154)
            VStack(alignment: .leading, spacing: 10) {
                Text(book.lastRead == nil ? "НА ПОЛКЕ" : "СЕЙЧАС ЧИТАЮ")
                    .font(.caption2.weight(.bold)).tracking(1.7).foregroundStyle(Color.jade)
                Text(book.title).font(.system(.title, design: .serif, weight: .semibold)).lineLimit(2)
                if library.books.count == 1 && book.author.contains("InkMind") {
                    Text("В режиме «ИИ» обведите слово «астролябия».")
                        .foregroundStyle(.secondary).font(.subheadline)
                }
                Button { open(book) } label: {
                    Label(book.lastRead == nil ? "Читать" : "Продолжить", systemImage: "book")
                        .padding(.horizontal, 6)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .background(Color.jade.opacity(0.075), in: RoundedRectangle(cornerRadius: 24))
    }
}

private struct Cover: View {
    let book: Book
    private var tone: Color {
        let options: [Color] = [Color(red: 0.1, green: 0.29, blue: 0.3),
            Color(red: 0.48, green: 0.24, blue: 0.2), Color(red: 0.2, green: 0.23, blue: 0.38),
            Color(red: 0.31, green: 0.29, blue: 0.23)]
        return options[book.title.utf8.reduce(0) { ($0 + Int($1)) % options.count }]
    }
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                if book.hasCover, let image = UIImage(contentsOfFile: book.preview.path) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: w, height: h)
                } else {
                    LinearGradient(colors: [tone, tone.opacity(0.9), tone], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Canvas { canvas, size in
                        let gold = Color(red: 0.95, green: 0.84, blue: 0.6)
                        let orb = CGRect(x: w * 0.39, y: h * 0.5, width: w * 0.24, height: w * 0.24)
                        canvas.fill(Path(ellipseIn: orb), with: .color(gold))
                        for n in 0..<12 {
                            var wave = Path()
                            let y = h * 0.68 + CGFloat(n) * h * 0.025
                            wave.move(to: CGPoint(x: 0, y: y))
                            wave.addCurve(to: CGPoint(x: w, y: y - 10),
                                          control1: CGPoint(x: w * 0.34, y: y - 26),
                                          control2: CGPoint(x: w * 0.7, y: y + 18))
                            canvas.stroke(wave, with: .color(gold.opacity(0.7)), lineWidth: 0.7)
                        }
                    }
                    VStack {
                        Text(book.format).font(.system(size: w * 0.054, weight: .semibold)).tracking(2)
                        Text(book.title).font(.system(size: w * 0.13, weight: .medium, design: .serif))
                            .minimumScaleFactor(0.65).multilineTextAlignment(.center).lineLimit(3)
                            .frame(height: h * 0.30)
                        Spacer()
                    }.padding(.top, w * 0.12).padding(.horizontal, w * 0.1).foregroundStyle(.white)
                }
                LinearGradient(colors: [.black.opacity(0.23), .white.opacity(0.13), .black.opacity(0.16), .clear],
                               startPoint: .leading, endPoint: UnitPoint(x: 0.09, y: 0.5))
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .shadow(color: .black.opacity(0.22), radius: 5, x: 2, y: 5)
        }.accessibilityHidden(true)
    }
}
