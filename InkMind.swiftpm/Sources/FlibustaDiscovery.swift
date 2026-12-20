import SwiftUI

enum ShopSection: String, CaseIterable {
    case start = "Витрина", latest = "Новинки", genres = "Жанры", favorites = "Отложено"
    var symbol: String {
        switch self {
        case .start: return "books.vertical"
        case .latest: return "calendar"
        case .genres: return "square.grid.2x2"
        case .favorites: return "heart"
        }
    }
}

@MainActor
final class FlibustaDiscovery: ObservableObject {
    struct PathEntry {
        var title: String
        var root: URL
        var page = OPDSPage()
        var visited = Set<URL>()
    }

    @Published private(set) var showingSnapshot = false
    @Published private(set) var shelves = [PathEntry]()
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var screen = UUID()
    @Published private(set) var tab = ShopSection.start
    @Published private(set) var saved: [OPDSBook]
    @Published private(set) var previews = [OPDSSection]()
    @Published private(set) var featured = OPDSPage()
    private var running: Task<Void,Never>?
    private var genreTask: Task<Void,Never>?
    private static let key = "shop.flibusta.list"
    var current: PathEntry? { shelves.last }
    var page: OPDSPage { current?.page ?? OPDSPage() }

    init() {
        let bytes = UserDefaults.standard.data(forKey:Self.key) ?? Data()
        saved = ((try? JSONDecoder().decode([OPDSBook].self,from:bytes)) ?? []).map(\.directEdition)
    }

    func toggle(_ book: OPDSBook) {
        if saved.contains(where:{$0.id == book.id}) {
            saved.removeAll { $0.id == book.id }
        } else {
            saved.insert(book,at:0)
        }
        if let bytes = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(bytes,forKey:Self.key)
        }
    }

    func open(_ choice: ShopSection) {
        cancel()
        tab = choice
        shelves = []
        screen = UUID()
        switch choice {
        case .start, .latest:
            if featured.books.isEmpty {
                enter(title:"Новые и обновлённые",url:Flibusta.newBooks)
            } else {
                shelves = [PathEntry(title:"Новые и обновлённые",root:Flibusta.newBooks,page:featured,
                                     visited:[Flibusta.newBooks])]
            }
            if previews.isEmpty { loadGenres() }
        case .genres:
            enter(title:"Все жанры",url:Flibusta.genres)
        case .favorites: break
        }
    }

    func enter(title: String, url: URL) {
        guard shelves.count < 12, !shelves.contains(where:{ $0.root == url }) else { return }
        cancel()
        shelves.append(PathEntry(title:title,root:url))
        screen = UUID()
        load()
    }

    func pop() {
        cancel()
        if shelves.count > 1 { shelves.removeLast() } else { open(tab) }
        screen = UUID()
        if let current, current.visited.isEmpty { load() }
    }

    private func cancel() {
        running?.cancel()
        showingSnapshot = false
        busy = false
        message = nil
    }

    private func loadGenres(refresh:Bool = false) {
        genreTask?.cancel()
        genreTask = Task { [weak self] in
            if !refresh, let previous = await FlibustaClient.preview(Flibusta.genres), !Task.isCancelled {
                self?.previews = previous.sections
            }
            if let feed = try? await FlibustaClient.page(Flibusta.genres,refresh:refresh), !Task.isCancelled {
                self?.previews = feed.sections
            }
        }
    }

    func load(refresh: Bool = false) {
        guard var entry = current else { return }
        if refresh {
            entry = PathEntry(title:entry.title,root:entry.root)
            if tab == .start { loadGenres(refresh:true) }
        }
        let url = entry.page.next ?? entry.root
        guard !entry.visited.contains(url) else { return }
        cancel()
        busy = true
        running = Task { [weak self] in
            do {
                // Keep the live request independent of the snapshot. Replace, don't
                // append to, the old first page when the new response arrives.
                if !refresh, entry.visited.isEmpty, let old = await FlibustaClient.preview(url),
                   !Task.isCancelled, let self, self.current?.root == entry.root {
                    self.shelves[self.shelves.count-1].page = old
                    self.showingSnapshot = true
                }
                try Task.checkCancellation()
                let more = try await FlibustaClient.page(url,refresh:refresh)
                try Task.checkCancellation()
                guard let self, self.current?.root == entry.root else { return }
                entry.visited.insert(url)
                entry.page.append(more)
                if let next = entry.page.next, entry.visited.contains(next) { entry.page.next = nil }
                self.shelves[self.shelves.count-1] = entry
                self.showingSnapshot = false
                if url == Flibusta.newBooks { self.featured = entry.page }
                if entry.root == Flibusta.genres { self.previews = entry.page.sections }
                self.busy = false
            } catch {
                guard !Task.isCancelled else { return }
                self?.message = FlibustaStore.message(error)
                self?.busy = false
            }
        }
    }
}

struct DatedEditions: Identifiable {
    let id: String
    let label: String
    let books: [OPDSBook]

    static func label(for day: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier:"en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from:day) else { return "Без точной даты" }
        parser.locale = Locale(identifier:"ru_RU")
        parser.dateFormat = "d MMMM yyyy"
        return parser.string(from:date)
    }

    static func groups(_ items: [OPDSBook]) -> [Self] {
        let groups = Dictionary(grouping:items) { $0.addedDay ?? "" }
        return groups.keys.sorted(by:>).map { day in
            DatedEditions(id:day,label:label(for:day),books:groups[day] ?? [])
        }
    }
}
