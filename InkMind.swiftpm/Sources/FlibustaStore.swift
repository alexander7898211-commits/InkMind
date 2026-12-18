import SwiftUI
import ImageIO

// Only cache downsampled artwork. The original catalogue image may be a full-size scan.
enum OPDSArtwork {
    private static let cache: NSCache<NSURL,UIImage> = {
        let c = NSCache<NSURL,UIImage>()
        c.countLimit = 64
        c.totalCostLimit = 18 * 1024 * 1024
        return c
    }()

    static func cached(_ url: URL?) -> UIImage? {
        guard let url else { return nil }
        return cache.object(forKey:url as NSURL)
    }

    static func thumbnail(_ url: URL?) async -> UIImage? {
        guard let url else { return nil }
        if let image = cached(url) { return image }
        guard let data = try? await FlibustaClient.fetch(url,limit:4_000_000,timeout:12),
              !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                       kCGImageSourceCreateThumbnailWithTransform:true,
                       kCGImageSourceShouldCacheImmediately:true,
                       kCGImageSourceThumbnailMaxPixelSize:480] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source,0,options) else { return nil }
        let result = UIImage(cgImage:cg)
        cache.setObject(result,forKey:url as NSURL,cost:cg.bytesPerRow * cg.height)
        return result
    }
}

final class OPDSExport: Identifiable {
    let file: URL
    init(file: URL) { self.file = file }
    deinit { try? FileManager.default.removeItem(at:file.deletingLastPathComponent()) }
}

@MainActor
final class FlibustaStore: ObservableObject {
    @Published var query = ""
    @Published var scope = Flibusta.Scope.books
    @Published private(set) var searchTerm = ""
    @Published private(set) var author: OPDSAuthor?
    @Published private(set) var page = OPDSPage()
    @Published private(set) var busy = false
    @Published private(set) var issue: String?
    @Published private(set) var pageID = UUID()

    @Published private(set) var active: OPDSBook?
    @Published private(set) var phase = ""
    @Published var added: OPDSBook?
    @Published var downloadIssue: String?
    @Published var export: OPDSExport?
    // Keep only the verdict, scoped to this shop session and the exact edition ID.
    @Published private var artworkChecks = [String:EditionIllustrations]()
    private var lookup: Task<Void,Never>?
    private var transfer: Task<Void,Never>?
    private var authorResults: OPDSPage?
    private var visited = Set<URL>()

    func pictureStatus(_ item:OPDSBook) -> EditionIllustrations {
        let cached = artworkChecks[item.id]
        if cached == .inPreview { return .inPreview }
        let metadata = item.illustrations
        return metadata == .unknown ? cached ?? .unknown : metadata
    }

    func inspectPictures(_ item:OPDSBook) async throws {
        guard !item.needsDetails else { return }
        let status = pictureStatus(item)
        if status != .unknown {
            if artworkChecks[item.id] != status { artworkChecks[item.id] = status }
            return
        }
        guard item.links[.fb2] != nil || item.links[.epub] != nil else { return }
        try await Task.sleep(for:.milliseconds(280))
        let result = try await FlibustaClient.samplePictures(item)
        try Task.checkCancellation()
        artworkChecks[item.id] = result
    }

    func reset() {
        lookup?.cancel()
        busy = false
        searchTerm = ""
        author = nil
        authorResults = nil
        issue = nil
        clearPage()
    }

    private func clearPage() {
        visited.removeAll()
        page = OPDSPage()
        pageID = UUID()
    }

    func search() {
        reset()
        searchTerm = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !searchTerm.isEmpty else { return }
        guard searchTerm.count <= 200 else {
            issue = "Сократите запрос до 200 символов."
            return
        }
        load()
    }

    func select(_ choice: OPDSAuthor) {
        authorResults = page
        author = choice
        clearPage()
        load()
    }

    func back() {
        let previous = authorResults
        let term = searchTerm
        reset()
        searchTerm = term
        page = previous ?? OPDSPage()
    }

    func load() {
        lookup?.cancel()
        let next = page.next, selected = author, term = searchTerm, mode = scope
        busy = true
        issue = nil
        lookup = Task {
            do {
                let more: OPDSPage
                if let next {
                    let words = selected == nil && mode == .authors ?
                        Flibusta.normalized(term).components(separatedBy:" ") : []
                    more = try await FlibustaClient.page(next,matching:words)
                } else if let selected {
                    more = try await FlibustaClient.page(selected.books)
                } else {
                    more = try await FlibustaClient.search(term,scope:mode)
                }
                try Task.checkCancellation()
                if let next { visited.insert(next) }
                page.append(more)
                if let link = page.next, visited.contains(link) { page.next = nil }
            } catch {
                guard !Task.isCancelled else { return }
                issue = Self.message(error)
            }
            busy = false
        }
    }

    func cancelDownload() { transfer?.cancel() }

    func download(_ item: OPDSBook, format: OPDSFormat, into library: Library) {
        guard active == nil else { return }
        active = item
        phase = "Скачиваю \(format.label)"
        added = nil
        downloadIssue = nil
        transfer = Task {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            var exporting = false
            defer {
                if !exporting { try? FileManager.default.removeItem(at:folder) }
                active = nil
                transfer = nil
                phase = ""
            }
            do {
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let file = try await FlibustaClient.download(item,format:format,folder:folder)
                try Task.checkCancellation()
                if format.external {
                    exporting = true
                    export = OPDSExport(file:file)
                } else {
                    phase = "Добавляю в библиотеку"
                    let cover = OPDSArtwork.cached(item.cover)?.jpegData(compressionQuality:0.86)
                    try await library.addOPDS(item,file:file,cover:cover)
                    added = item
                }
            } catch {
                guard !Task.isCancelled else { return }
                downloadIssue = "\(format.label) · " + Self.message(error)
            }
        }
    }

    private static func message(_ error: Error) -> String {
        if let network = error as? URLError {
            if network.code == .notConnectedToInternet { return "Для «Флибусты» нужен интернет. Скачанные книги можно читать без сети." }
            if network.code == .timedOut { return "Сервер «Флибусты» долго не отвечает. Повторите попытку позже." }
            return OPDSFailure.unavailable.localizedDescription
        }
        return error.localizedDescription
    }
}
