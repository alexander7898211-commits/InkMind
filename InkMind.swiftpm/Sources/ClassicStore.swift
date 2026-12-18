import SwiftUI

struct ClassicFilters: Equatable {
    var query = ""
    var genre = ""
    var author: String?
    var length = ClassicLength.all
    var order = ClassicOrder.picks
    var saved = false
    var browsing: Bool { self == ClassicFilters() }
}

@MainActor
final class ClassicStore: ObservableObject {
    @Published private(set) var index: ClassicIndex?
    @Published var filters = ClassicFilters()
    @Published var saved: Set<Int> = Set(UserDefaults.standard.array(forKey:"classics.saved") as? [Int] ?? []) {
        didSet { UserDefaults.standard.set(Array(saved),forKey:"classics.saved") }
    }
    @Published private(set) var results = [Classic]()
    @Published private(set) var active: Classic?
    @Published private(set) var phase = ""
    @Published var lastAdded: Classic?
    @Published var issue: String?
    @Published var pace = max(60,min(600,UserDefaults.standard.object(forKey:"classics.pace") as? Int ?? 200)) {
        didSet { UserDefaults.standard.set(pace,forKey:"classics.pace") }
    }
    private var job: Task<Void,Never>?
    private var searchTask: Task<Void,Never>?

    func load() async {
        guard index == nil else { return }
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource:"Classics",withExtension:"json") else {
            issue = CatalogError.unavailable.localizedDescription
            return
        }
        do {
            let loaded = try await Task.detached(priority:.userInitiated) {
                try ClassicIndex(data:Data(contentsOf:url))
            }.value
            index = loaded
            runSearch()
        } catch { issue = CatalogError.unavailable.localizedDescription }
    }

    func runSearch(debounce: Bool = false) {
        guard let index else { return }
        searchTask?.cancel()
        let current = filters, speed = pace, picks = saved
        searchTask = Task {
            if debounce { try? await Task.sleep(for:.milliseconds(145)) }
            guard !Task.isCancelled else { return }
            let matches = await Task.detached(priority:.userInitiated) {
                index.search(current.query,genre:current.genre,length:current.length,pace:speed,
                             order:current.order,saved:current.saved ? picks : nil,author:current.author)
            }.value
            guard !Task.isCancelled else { return }
            results = matches
        }
    }

    func toggle(_ item: Classic) {
        if saved.contains(item.id) { saved.remove(item.id) } else { saved.insert(item.id) }
        if filters.saved { runSearch() }
    }

    func cancel() { job?.cancel() }

    func download(_ item: Classic, into library: Library) {
        guard let index, active == nil else { return }
        active = item
        phase = "Скачиваю текст"
        lastAdded = nil
        issue = nil
        job = Task {
            defer { active = nil; job = nil; phase = "" }
            do {
                let text = try await index.download(item)
                try Task.checkCancellation()
                phase = "Собираю EPUB"
                let cover = ClassicCover.jpeg(item)
                try await library.addClassic(item,text:text,cover:cover)
                lastAdded = item
            } catch {
                guard !Task.isCancelled else { return }
                if let failure = error as? URLError {
                    issue = failure.code == .notConnectedToInternet ?
                        "Нет подключения. Отложите книгу и скачайте её, когда появится интернет." :
                        "Не удалось связаться с GitHub. Проверьте подключение и повторите загрузку."
                } else { issue = error.localizedDescription }
            }
        }
    }
}

struct CatalogButton: View {
    let present: () -> Void
    @AppStorage("paper") private var paper = Paper.paper

    var body: some View {
        Button(action:present) {
            ViewThatFits(in:.horizontal) {
                Label("Скачать книгу",systemImage:"arrow.down.circle")
                    .fixedSize().padding(.horizontal,13)
                Image(systemName:"arrow.down.circle").font(.title3).frame(width:44)
            }.font(.subheadline.weight(.medium)).frame(minHeight:43)
                .overlay(RoundedRectangle(cornerRadius:6).stroke(paper.print.opacity(0.55)))
        }.buttonStyle(.plain).accessibilityLabel("Скачать книгу")
    }
}

struct ClassicTransfer: View {
    @ObservedObject var store: ClassicStore
    @ObservedObject var library: Library
    let read: (Book) -> Void
    @AppStorage("paper") private var paper = Paper.paper

    var body: some View {
        if let item = store.active {
            HStack(spacing:12) {
                ProgressView()
                VStack(alignment:.leading,spacing:3) {
                    Text(store.phase).font(.subheadline.bold())
                    Text(item.title).font(.caption).lineLimit(1)
                }
                Spacer()
                Button("Отменить") { store.cancel() }.font(.subheadline)
            }.padding(14).background(paper.color)
        } else if let item = store.lastAdded, let book = library.books.first(where:{$0.catalogSource == item.sourceID}) {
            HStack(spacing:12) {
                Image(systemName:"checkmark.circle.fill")
                VStack(alignment:.leading,spacing:3) {
                    Text("В библиотеке · GitHub").font(.subheadline.bold())
                    Text(item.title).font(.caption).lineLimit(1)
                }
                Spacer()
                Button("Читать") { read(book) }.font(.subheadline.bold())
                Button { store.lastAdded = nil } label: {
                    Image(systemName:"xmark").frame(width:40,height:40)
                }.accessibilityLabel("Скрыть")
            }.padding(.horizontal,14).padding(.vertical,8).background(paper.color)
        }
    }
}
