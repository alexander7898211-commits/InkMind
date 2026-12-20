import SwiftUI
import ImageIO
import CryptoKit

// Only cache downsampled artwork. The original catalogue image may be a full-size scan.
enum OPDSArtwork {
    private static let disk = Thumbnails()
    private static let downloads = Downloads()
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
        guard let url, !Task.isCancelled else { return nil }
        if let image = cached(url) { return image }
        // Hits on disk never queue behind slow requests to the catalogue.
        if let image = await disk.read(url) { return image }
        return await downloads.image(url)
    }

    private static func decode(_ data: Data) -> UIImage? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData,
                [kCGImageSourceShouldCache:false] as CFDictionary) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                       kCGImageSourceCreateThumbnailWithTransform:true,
                       kCGImageSourceShouldCacheImmediately:true,
                       kCGImageSourceThumbnailMaxPixelSize:480] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source,0,options) else { return nil }
        return UIImage(cgImage:cg)
    }

    private static func remember(_ image: UIImage, _ url: URL) {
        guard let cg = image.cgImage else { return }
        cache.setObject(image,forKey:url as NSURL,cost:cg.bytesPerRow * cg.height)
    }

    private actor Thumbnails {
        private let directory = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)
            .first?.appendingPathComponent("OPDSArtwork-v1",isDirectory:true)
        private let lifetime: TimeInterval = 30 * 24 * 3600
        private let maxFile = 512 * 1024
        private let keys: Set<URLResourceKey> = [.fileSizeKey,.contentModificationDateKey,.isRegularFileKey]
        private var indexed = false
        private var files: [URL:(bytes:Int,date:Date)] = [:]

        private func location(_ url: URL) -> URL? {
            let hash = SHA256.hash(data:Data(url.absoluteString.utf8)).map { String(format:"%02x",$0) }.joined()
            return directory?.appendingPathComponent(hash + ".jpg")
        }

        private func record(_ file: URL) -> (bytes:Int,date:Date)? {
            guard let info = try? file.resourceValues(forKeys:keys), info.isRegularFile == true,
                  let bytes = info.fileSize, let date = info.contentModificationDate else { return nil }
            return (bytes,date)
        }

        private func remove(_ file: URL) {
            try? FileManager.default.removeItem(at:file)
            files[file] = nil
        }

        func read(_ url: URL) -> UIImage? {
            guard !Task.isCancelled else { return nil }
            if let image = OPDSArtwork.cached(url) { return image }
            guard let file = location(url), let info = record(file) else { return nil }
            guard info.bytes <= maxFile, info.date.timeIntervalSinceNow > -lifetime,
                  let data = try? Data(contentsOf:file),
                  let image = autoreleasepool(invoking:{ OPDSArtwork.decode(data) }) else {
                if !Task.isCancelled { remove(file) }
                return nil
            }
            OPDSArtwork.remember(image,url)
            return image
        }

        func write(_ data: Data, for url: URL) {
            guard data.count <= maxFile, let directory, let file = location(url) else { return }
            do {
                let manager = FileManager.default
                try manager.createDirectory(at:directory,withIntermediateDirectories:true)
                // Scan only on the first write, keeping the initial onscreen read cheap.
                if !indexed {
                    for entry in try manager.contentsOfDirectory(at:directory,includingPropertiesForKeys:Array(keys))
                    where entry.pathExtension == "jpg" {
                        guard let info = record(entry) else { continue }
                        if info.date.timeIntervalSinceNow <= -lifetime { remove(entry) }
                        else { files[entry] = info }
                    }
                    indexed = true
                }
                try data.write(to:file,options:.atomic)
                files[file] = (data.count,Date())
                var bytes = files.values.reduce(0) { $0 + $1.bytes }
                while files.count > 512 || bytes > 32 * 1024 * 1024 {
                    guard let oldest = files.min(by:{ $0.value.date < $1.value.date }) else { break }
                    bytes -= oldest.value.bytes
                    remove(oldest.key)
                }
            } catch { /* A missing cache must not prevent displaying a cover. */ }
        }
    }

    private actor Downloads {
        private final class Job {
            let id = UUID()
            var observers: [UUID:CheckedContinuation<UIImage?,Never>] = [:]
            var worker: Task<Void,Never>?
        }
        private var jobs: [URL:Job] = [:]
        private var pending: [URL] = []
        private var running = 0

        func image(_ url: URL) async -> UIImage? {
            let ticket = UUID()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { (reply: CheckedContinuation<UIImage?,Never>) in
                    guard !Task.isCancelled else { reply.resume(returning:nil); return }
                    if let hit = OPDSArtwork.cached(url) { reply.resume(returning:hit); return }
                    let job = jobs[url] ?? Job()
                    if jobs[url] == nil { jobs[url] = job; pending.append(url) }
                    job.observers[ticket] = reply
                    pump()
                }
            } onCancel: {
                Task { await self.cancel(url,ticket) }
            }
        }

        private func cancel(_ url: URL, _ ticket: UUID) {
            guard let job = jobs[url], let reply = job.observers.removeValue(forKey:ticket) else { return }
            reply.resume(returning:nil)
            guard job.observers.isEmpty else { return }
            jobs[url] = nil
            if let worker = job.worker { worker.cancel() }
            else { pending.removeAll { $0 == url } }
        }

        private func pump() {
            while running < 2, !pending.isEmpty {
                let url = pending.removeFirst()
                guard let job = jobs[url] else { continue }
                let id = job.id
                running += 1
                job.worker = Task.detached(priority:.userInitiated) {
                    var image: UIImage?
                    if !Task.isCancelled, let data = try? await FlibustaClient.artwork(url) {
                        image = autoreleasepool { OPDSArtwork.decode(data) }
                    }
                    let accepted = await self.publish(url,id,image)
                    await self.finished()
                    if accepted, let image,
                       let jpeg = autoreleasepool(invoking:{ image.jpegData(compressionQuality:0.86) }) {
                        await OPDSArtwork.disk.write(jpeg,for:url)
                    }
                }
            }
        }

        private func publish(_ url: URL, _ id: UUID, _ image: UIImage?) -> Bool {
            // A cancelled worker can finish after a new view requested the same URL.
            guard let job = jobs[url], job.id == id else { return false }
            jobs[url] = nil
            if let image { OPDSArtwork.remember(image,url) }
            for reply in job.observers.values { reply.resume(returning:image) }
            return true
        }

        private func finished() {
            running -= 1
            pump()
        }
    }
}

final class OPDSExport: Identifiable {
    let file: URL
    init(file: URL) { self.file = file }
    deinit { try? FileManager.default.removeItem(at:file.deletingLastPathComponent()) }
}

@MainActor
final class OPDSTransferState: ObservableObject {
    @Published private(set) var progress: OPDSProgress?
    private var current: UUID?

    func begin() -> UUID {
        let id = UUID()
        current = id
        progress = nil
        return id
    }

    func update(_ next:OPDSProgress, id:UUID) {
        guard current == id, next.received >= (progress?.received ?? 0) else { return }
        if progress?.fraction == 1, next.total == nil { return }
        progress = next
    }

    func clear() {
        current = nil
        progress = nil
    }
}

@MainActor
final class FlibustaStore: ObservableObject {
    @Published var query = ""
    @Published var scope = Flibusta.Scope.books
    @Published private(set) var searchTerm = ""
    @Published private(set) var author: OPDSAuthor?
    @Published private(set) var page = OPDSPage()
    @Published private(set) var provisional = false
    @Published private(set) var busy = false
    @Published private(set) var issue: String?
    @Published private(set) var pageID = UUID()

    @Published private(set) var active: OPDSBook?
    @Published private(set) var phase = ""
    let transferState = OPDSTransferState()
    private var failed: (book:OPDSBook,format:OPDSFormat)?
    var retryFormat:OPDSFormat? { failed?.format }
    var alternativeFormat:OPDSFormat? {
        guard let failed else { return nil }
        return failed.book.formats.first { $0 != failed.format && !$0.external }
    }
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
        provisional = false
        page = OPDSPage()
        pageID = UUID()
    }

    func search() {
        if busy, author == nil, Flibusta.normalized(searchTerm) == Flibusta.normalized(query) { return }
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
        authorResults = provisional ? nil : page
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
        if previous == nil { load() }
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
                    more = try await FlibustaClient.page(next)
                } else if let selected {
                    more = try await FlibustaClient.page(selected.books)
                } else {
                    if let matches = await FlibustaClient.suggestions(term,scope:mode) {
                        try Task.checkCancellation()
                        page = matches
                        provisional = true
                    }
                    more = try await FlibustaClient.search(term,scope:mode)
                }
                try Task.checkCancellation()
                if let next { visited.insert(next) }
                if provisional { page = OPDSPage(); provisional = false }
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

    func retry(_ format:OPDSFormat, into library:Library) {
        guard let failed, failed.book.links[format] != nil else { return }
        download(failed.book,format:format,into:library)
    }

    private func receive(_ item:OPDSBook, format:OPDSFormat, folder:URL) async throws -> URL {
        let state = transferState
        for attempt in 1...2 {
            try Task.checkCancellation()
            let id = state.begin()
            phase = attempt == 1 ? "Скачиваю \(format.label)" : "Повторная загрузка \(format.label) · 2 из 2"
            do {
                return try await FlibustaClient.download(item,format:format,folder:folder) { update in
                    Task { @MainActor in state.update(update,id:id) }
                }
            } catch {
                try Task.checkCancellation()
                guard attempt == 1, OPDSResponseError.canRetry(error) else { throw error }
                phase = "Связь прервалась. Повторяю загрузку"
                try await Task.sleep(for:.milliseconds(300))
            }
        }
        throw OPDSFailure.unavailable
    }

    func download(_ item: OPDSBook, format: OPDSFormat, into library: Library) {
        guard active == nil else { return }
        failed = nil
        active = item
        phase = "Скачиваю \(format.label)"
        added = nil
        downloadIssue = nil
        transfer = Task {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            var exporting = false
            var importing = false
            defer {
                if !exporting { try? FileManager.default.removeItem(at:folder) }
                active = nil
                transfer = nil
                phase = ""
                transferState.clear()
            }
            do {
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let file = try await receive(item,format:format,folder:folder)
                try Task.checkCancellation()
                if format.external {
                    exporting = true
                    export = OPDSExport(file:file)
                } else {
                    importing = true
                    phase = "Добавляю в библиотеку"
                    let cover = OPDSArtwork.cached(item.cover)?.jpegData(compressionQuality:0.86)
                    try await library.addOPDS(item,file:file,cover:cover)
                    added = item
                }
            } catch {
                guard !Task.isCancelled else { return }
                failed = (item,format)
                let step = importing ? "Файл получен, но не удалось добавить его в библиотеку." :
                    (error is BookError ? "Не удалось разобрать архив." : "Не удалось получить файл.")
                downloadIssue = "\(item.title) · \(format.label)\n\(step) " + Self.message(error)
            }
        }
    }

    static func message(_ error: Error) -> String {
        if let network = error as? URLError {
            if network.code == .notConnectedToInternet { return "Для «Флибусты» нужен интернет. Скачанные книги можно читать без сети." }
            if network.code == .timedOut { return "Сервер «Флибусты» долго не отвечает. Повторите попытку позже." }
            if network.code == .networkConnectionLost { return "Связь с сервером прервалась." }
            if network.code == .cannotConnectToHost || network.code == .cannotFindHost {
                return "Не удалось подключиться к серверу. Проверьте доступ к каталогу."
            }
            return OPDSFailure.unavailable.localizedDescription
        }
        return error.localizedDescription
    }
}
