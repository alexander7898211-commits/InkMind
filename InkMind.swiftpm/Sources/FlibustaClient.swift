import Foundation

struct OPDSProgress: Sendable {
    let received: Int64
    let total: Int64?
    let speed: Double
    var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return min(1, max(0, Double(received) / Double(total)))
    }
}

enum OPDSResponseError: LocalizedError {
    case status(Int), incomplete, redirect
    var errorDescription: String? {
        switch self {
        case .status(403), .status(401), .status(451):
            return "Сервер ограничил доступ к этому файлу или разделу."
        case .status(404), .status(410):
            return "Сервер больше не находит этот файл или раздел."
        case .status(429): return "Слишком много запросов. Повторите попытку через несколько минут."
        case .status(let code): return "Сервер вернул ошибку HTTP \(code)."
        case .incomplete: return "Соединение прервалось до конца файла."
        case .redirect: return "Каталог перенаправил запрос на неподдерживаемый адрес."
        }
    }

    static func canRetry(_ error: Error) -> Bool {
        if let network = error as? URLError {
            return [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(network.code)
        }
        switch error as? OPDSResponseError {
        case .incomplete, .status(408), .status(502), .status(503), .status(504): return true
        default: return false
        }
    }
}

// One request per task. All mutable byte counters and file operations are confined
// to the session's serial delegate queue, including the final close before import.
private final class OPDSResponse {
    let limit: Int
    let file: URL?
    let report: (@Sendable (OPDSProgress) -> Void)?
    let continuation: CheckedContinuation<Data,Error>
    var failure: Error?
    var accepted = false
    var buffer = Data()
    var output: FileHandle?
    var received: Int64 = 0
    var expected: Int64?
    var previous: Int64 = 0
    var started: TimeInterval = 0
    var last: TimeInterval = 0
    var speed: Double = 0

    init(limit:Int, file:URL?, report:(@Sendable (OPDSProgress)->Void)?, continuation:CheckedContinuation<Data,Error>) {
        self.limit=limit
        self.file=file
        self.report=report
        self.continuation=continuation
    }

    func accept(_ response:URLResponse) throws {
        guard let http = response as? HTTPURLResponse, let final = http.url,
              Flibusta.trusted(final) else { throw OPDSFailure.unavailable }
        guard http.statusCode == 200 else { throw OPDSResponseError.status(http.statusCode) }
        let length = http.value(forHTTPHeaderField:"Content-Length").flatMap(Int64.init) ?? http.expectedContentLength
        guard length <= Int64(limit) else { throw OPDSFailure.tooLarge }
        // URLSession delivers decoded bytes. Only compare with Content-Length for identity.
        let encoding = http.value(forHTTPHeaderField:"Content-Encoding")?.lowercased()
        if length > 0 && (encoding == nil || encoding == "identity") { expected = length }
        if let file {
            try Data().write(to:file,options:.atomic)
            output = try FileHandle(forWritingTo:file)
        } else if let expected { buffer.reserveCapacity(Int(expected)) }
        started = ProcessInfo.processInfo.systemUptime
        last = started
        accepted = true
        if let expected { report?(OPDSProgress(received:0,total:expected,speed:0)) }
    }

    func append(_ data:Data) throws {
        guard accepted, !data.isEmpty else { return }
        guard Int64(data.count) <= Int64(limit) - received else { throw OPDSFailure.tooLarge }
        if let output { try output.write(contentsOf:data) } else { buffer.append(data) }
        received += Int64(data.count)
        if let expected, received > expected { throw OPDSResponseError.incomplete }
        publish(complete:false)
    }

    private func publish(complete:Bool) {
        guard let report else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let interval = now - last
        guard complete || previous == 0 || interval >= 0.20 else { return }
        if interval >= 0.15 && received > previous {
            let recent = Double(received - previous) / interval
            speed = speed > 0 ? 0.6 * speed + 0.4 * recent : recent
        }
        if complete && now - started > 0.05 { speed = Double(received) / (now - started) }
        last = now
        previous = received
        report(OPDSProgress(received:received, total:complete ? received : expected, speed:speed))
    }

    func finish(_ networkError:Error?) {
        do {
            if let error = failure ?? networkError { throw error }
            guard accepted, received > 0, expected == nil || expected == received else {
                throw OPDSResponseError.incomplete
            }
            try output?.close()
            output = nil
            let data = try file.map { try Data(contentsOf:$0, options:.mappedIfSafe) } ?? buffer
            guard data.count == received else { throw OPDSResponseError.incomplete }
            publish(complete:true)
            continuation.resume(returning:data)
        } catch {
            try? output?.close()
            if let file, accepted { try? FileManager.default.removeItem(at:file) }
            continuation.resume(throwing:error)
        }
    }
}

// One connection pool for direct catalogue links, edition pages, covers and files.
// Admission is bounded by the artwork and edition queues before reaching URLSession.
final class OPDSChannel: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var requests = [Int:OPDSResponse]()
    private var session: URLSession!

    static func configure(_ config:URLSessionConfiguration, connections:Int, timeout:Double) {
        config.httpMaximumConnectionsPerHost = connections
        config.timeoutIntervalForResource = timeout
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
    }

    init(connections:Int, timeout:Double, configuration:URLSessionConfiguration = .ephemeral) {
        super.init()
        Self.configure(configuration,connections:connections,timeout:timeout)
        session = URLSession(configuration:configuration,delegate:self,delegateQueue:nil)
    }

    func invalidate() { session.invalidateAndCancel() }

    func load(_ request:URLRequest, limit:Int, to file:URL? = nil,
              priority:Float = URLSessionTask.defaultPriority,
              progress:(@Sendable (OPDSProgress)->Void)? = nil) async throws -> Data {
        guard let url = request.url, Flibusta.trusted(url), limit > 0 else { throw OPDSFailure.unavailable }
        try Task.checkCancellation()
        let task = session.dataTask(with:request)
        task.priority = file != nil ? URLSessionTask.highPriority : priority
        let data:Data = try await withTaskCancellationHandler(operation:{
            try await withCheckedThrowingContinuation { continuation in
                let response = OPDSResponse(limit:limit,file:file,report:progress,continuation:continuation)
                lock.withLock { requests[task.taskIdentifier] = response }
                // Cancellation can arrive before registration. In that case the
                // cancellation handler deliberately leaves the suspended task alone.
                if Task.isCancelled { task.cancel() } else { task.resume() }
            }
        },onCancel:{
            if self.lock.withLock({ self.requests[task.taskIdentifier] != nil }) { task.cancel() }
        })
        try Task.checkCancellation()
        return data
    }

    private func response(for task:URLSessionTask) -> OPDSResponse? {
        lock.withLock { requests[task.taskIdentifier] }
    }

    func urlSession(_ session:URLSession, task:URLSessionTask,
                    willPerformHTTPRedirection response:HTTPURLResponse, newRequest request:URLRequest,
                    completionHandler:@escaping (URLRequest?) -> Void) {
        guard let url = request.url, Flibusta.trusted(url) else {
            self.response(for:task)?.failure = OPDSResponseError.redirect
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive response:URLResponse,
                    completionHandler:@escaping (URLSession.ResponseDisposition) -> Void) {
        guard let pending = self.response(for:dataTask), pending.failure == nil else {
            completionHandler(.cancel)
            return
        }
        do {
            try pending.accept(response)
            completionHandler(.allow)
        } catch {
            pending.failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive data:Data) {
        guard let pending = response(for:dataTask), pending.failure == nil else { return }
        do { try pending.append(data) }
        catch { pending.failure = error; dataTask.cancel() }
    }

    func urlSession(_ session:URLSession, task:URLSessionTask, didCompleteWithError error:Error?) {
        let pending = lock.withLock { requests.removeValue(forKey:task.taskIdentifier) }
        pending?.finish(error)
    }
}

// Only the two public front pages and parsed edition metadata are eligible for
// disk caching. No search terms, HTML, review bodies or book files are persisted.
actor FlibustaSnapshots {
    private let directory: URL?
    private var written: [URL:Date]?
    init(directory: URL? = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)
        .first?.appendingPathComponent("InkMind-Catalog-1",isDirectory:true)) {
        self.directory = directory
    }

    private func key(_ url: URL) -> String? {
        if url == Flibusta.newBooks { return "arrivals" }
        if url == Flibusta.genres { return "genres" }
        return nil
    }
    private func read<T:Decodable>(_ type:T.Type, _ name:String, age:TimeInterval) -> T? {
        guard let file = directory?.appendingPathComponent(name+".json"),
              let info = try? file.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey,.isRegularFileKey]),
              info.isRegularFile == true, let size = info.fileSize, size <= 512_000,
              let date = info.contentModificationDate, (0...age).contains(-date.timeIntervalSinceNow),
              let data = try? Data(contentsOf:file) else { return nil }
        return try? JSONDecoder().decode(type,from:data)
    }
    private func write<T:Encodable>(_ value:T, _ name:String) {
        guard let directory, let bytes = try? JSONEncoder().encode(value), bytes.count <= 512_000,
              !name.hasPrefix("edition-") || bytes.count <= 32_768 else { return }
        let file = directory.appendingPathComponent(name+".json")
        let manager = FileManager.default
        do {
            try manager.createDirectory(at:directory,withIntermediateDirectories:true)
            try bytes.write(to:file,options:.atomic)
            if !name.hasPrefix("edition-") { return }
            if written == nil {
                let paths = try manager.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.contentModificationDateKey])
                written = [:]
                for url in paths where url.lastPathComponent.hasPrefix("edition-") && url.pathExtension == "json" {
                    written?[url] = (try? url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                }
            }
            written?[file] = Date()
            while let count = written?.count, count > 384, let oldest = written?.min(by:{ $0.value < $1.value })?.key {
                written?[oldest] = nil
                try? manager.removeItem(at:oldest)
            }
        } catch { /* Missing cache entries always fall back to the catalogue. */ }
    }
    func remember(_ page:OPDSPage, for url:URL) {
        guard let name = key(url), !page.books.isEmpty || !page.sections.isEmpty else { return }
        write(page,name)
    }
    func snapshot(_ url:URL) -> OPDSPage? {
        guard let name = key(url), let p = read(OPDSPage.self,name,age:86_400),
              p.next.map(Flibusta.trusted) ?? true,
              p.sections.allSatisfy({ Flibusta.trusted($0.url) }),
              p.books.allSatisfy({ Flibusta.validID($0.id) }) else { return nil }
        var result = p
        result.books = p.books.map(\.directEdition)
        return result
    }
    func remember(_ item:OPDSBook) {
        if Flibusta.validID(item.id), !item.needsDetails { write(item,"edition-"+item.id) }
    }
    func edition(_ id:String) -> OPDSBook? {
        guard Flibusta.validID(id), let item = read(OPDSBook.self,"edition-"+id,age:21_600),
              item.id == id, !item.directEdition.needsDetails else { return nil }
        return item.directEdition
    }
}

// Search results live only in memory. Filter author names on a copy so a cached
// surname query cannot hide matches for another name.
actor OPDSPageCache {
    private var entries = [URL:(time:TimeInterval,page:OPDSPage)]()
    private let capacity = 20

    func get(_ url:URL, now:TimeInterval = ProcessInfo.processInfo.systemUptime) -> OPDSPage? {
        guard let entry = entries[url] else { return nil }
        let ttl:TimeInterval = url.path == "/new" ? 45 : 240
        guard now - entry.time < ttl else { entries[url] = nil; return nil }
        return entry.page
    }

    func suggestions(_ query:String, scope:Flibusta.Scope, now:TimeInterval = ProcessInfo.processInfo.systemUptime) -> OPDSPage {
        let term = Flibusta.normalized(query)
        var result = OPDSPage()
        guard term.count >= 2 else { return result }
        for entry in entries.values.sorted(by:{ $0.time > $1.time }) where now-entry.time < 240 {
            var partial = OPDSPage()
            if scope == .books {
                partial.books = entry.page.books.filter { Flibusta.normalized($0.title).contains(term) }
            } else {
                partial.authors = entry.page.authors.filter { Flibusta.normalized($0.name).contains(term) }
            }
            result.append(partial)
            if result.books.count + result.authors.count >= 40 { break }
        }
        return result
    }

    func put(_ page:OPDSPage, for url:URL, now:TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard page.books.count <= 120, page.authors.count <= 200, page.sections.count <= 300,
              !page.books.isEmpty || !page.authors.isEmpty || !page.sections.isEmpty else { return }
        if entries[url] == nil, entries.count >= capacity,
           let oldest = entries.min(by:{ $0.value.time < $1.value.time }) { entries[oldest.key] = nil }
        entries[url] = (now,page)
    }
}

// Coalesce repeated requests for a visible tile and its detail view. Reserve a
// separate network slot for a book the reader explicitly opens while scrolling.
private actor EditionPages {
    private struct Entry {
        let bytes:Data
        let date:TimeInterval
    }
    private final class Job {
        let id = UUID()
        let item:OPDSBook
        var opened = false
        var task:Task<Void,Never>?
        var waiters = [UUID:CheckedContinuation<Data,Error>]()
        init(_ item:OPDSBook) { self.item = item }
    }
    private var cache = [String:Entry]()
    private var jobs = [String:Job]()
    private var queue = [String]()
    private var running = 0

    func cached(_ id:String) -> Data? {
        guard let entry = cache[id] else { return nil }
        guard ProcessInfo.processInfo.systemUptime - entry.date < 240 else {
            cache[id] = nil
            return nil
        }
        return entry.bytes
    }

    func data(_ item:OPDSBook, opened:Bool) async throws -> Data {
        guard Flibusta.validID(item.id) else { throw OPDSFailure.badFeed }
        try Task.checkCancellation()
        if let hit = cached(item.id) { return hit }
        let ticket = UUID()
        return try await withTaskCancellationHandler(operation:{
            try await withCheckedThrowingContinuation { (reply:CheckedContinuation<Data,Error>) in
                guard !Task.isCancelled else { reply.resume(throwing:CancellationError()); return }
                let job = jobs[item.id] ?? Job(item)
                if jobs[item.id] == nil { jobs[item.id] = job; queue.append(item.id) }
                job.waiters[ticket] = reply
                if opened {
                    job.opened = true
                    if job.task == nil {
                        queue.removeAll { $0 == item.id }
                        queue.insert(item.id,at:0)
                    }
                }
                pump()
            }
        },onCancel:{
            Task { await self.cancel(item.id,ticket:ticket) }
        })
    }

    private func cancel(_ id:String,ticket:UUID) {
        guard let job = jobs[id], let reply = job.waiters.removeValue(forKey:ticket) else { return }
        reply.resume(throwing:CancellationError())
        guard job.waiters.isEmpty else { return }
        jobs[id] = nil
        queue.removeAll { $0 == id }
        job.task?.cancel()
    }

    private func pump() {
        while let id = queue.first, let job = jobs[id], running < (job.opened ? 4 : 3) {
            queue.removeFirst()
            running += 1
            let key = job.id, requested = job.opened
            job.task = Task { [item = job.item] in
                do {
                    let bytes = try await FlibustaClient.readEditionPage(item,opened:requested)
                    try Task.checkCancellation()
                    finish(id,key,.success(bytes))
                } catch { finish(id,key,.failure(error)) }
            }
        }
    }

    private func finish(_ id:String,_ key:UUID,_ result:Result<Data,Error>) {
        running -= 1
        defer { pump() }
        guard let job = jobs[id], job.id == key else { return }
        jobs[id] = nil
        if case .success(let bytes) = result {
            cache[id] = Entry(bytes:bytes,date:ProcessInfo.processInfo.systemUptime)
            var size = cache.values.reduce(0) { $0 + $1.bytes.count }
            while cache.count > 80 || size > 6 * 1024 * 1024 {
                guard let oldest = cache.min(by:{ $0.value.date < $1.value.date }) else { break }
                size -= oldest.value.bytes.count
                cache[oldest.key] = nil
            }
        }
        for reply in job.waiters.values { reply.resume(with:result) }
    }
}

enum FlibustaClient {
    // The preview has a fixed HTML address. Never follow it to a file or converter.
    private final class PreviewTransfer: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private static let site = OPDSChannel(connections:6,timeout:600)
    private static let pages = OPDSPageCache()
    private static let snapshots = FlibustaSnapshots()
    private static let editions = EditionPages()
    private static let previews:URLSession = {
        let config = URLSessionConfiguration.ephemeral
        OPDSChannel.configure(config,connections:1,timeout:12)
        return URLSession(configuration:config)
    }()
    private static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "iPad"
        return "InkMind/\(version) (iPad)"
    }()
    private static func request(_ url:URL, timeout:Double) -> URLRequest {
        var request = URLRequest(url:url,timeoutInterval:timeout)
        request.setValue(userAgent,forHTTPHeaderField:"User-Agent")
        return request
    }

    static func artwork(_ url:URL) async throws -> Data {
        try await site.load(request(url,timeout:12),limit:4_000_000,priority:URLSessionTask.lowPriority)
    }

    private static func listHTML(_ url:URL, limit:Int = 1_000_000, timeout:Double = 16) async throws -> String {
        var page = request(url,timeout:timeout)
        page.setValue("text/html",forHTTPHeaderField:"Accept")
        let data = try await site.load(page,limit:limit,priority:URLSessionTask.highPriority)
        try Task.checkCancellation()
        guard let html = String(data:data,encoding:.utf8) else { throw OPDSFailure.badFeed }
        return html
    }

    fileprivate static func readEditionPage(_ item:OPDSBook, opened:Bool) async throws -> Data {
        guard Flibusta.validID(item.id) else { throw OPDSFailure.badFeed }
        let url = Flibusta.base.appendingPathComponent("b/\(item.id)")
        var page = request(url,timeout:15)
        page.setValue("text/html",forHTTPHeaderField:"Accept")
        let data = try await site.load(page,limit:FlibustaCommunity.maxBytes,priority:opened ? URLSessionTask.highPriority : URLSessionTask.defaultPriority)
        guard let html = String(data:data,encoding:.utf8),
              CatalogDates.editionMarker(html,id:item.id) != nil else { throw OPDSFailure.badFeed }
        return data
    }

    static func cachedReviews(_ id:String) async -> FlibustaCommunity? {
        guard let data = await editions.cached(id) else { return nil }
        return FlibustaCommunity.parse(data,target:.reviews(id))
    }

    private static func loadDetails(_ item:OPDSBook, opened:Bool) async throws -> OPDSBook {
        guard item.needsDetails else { return item }
        if let hit = await snapshots.edition(item.id), item.formats.allSatisfy({ hit.directFile($0) == item.directFile($0) }) {
            return hit
        }
        try Task.checkCancellation()
        let data = try await editions.data(item,opened:opened)
        try Task.checkCancellation()
        guard let html = String(data:data,encoding:.utf8) else { throw OPDSFailure.badFeed }
        let edition = try CatalogDates.details(html,for:item)
        await snapshots.remember(edition)
        return edition
    }

    static func details(_ item:OPDSBook) async throws -> OPDSBook {
        try await loadDetails(item,opened:true)
    }

    static func tileDetails(_ item:OPDSBook) async throws -> OPDSBook {
        try await loadDetails(item,opened:false)
    }

    static func samplePictures(_ item:OPDSBook) async throws -> EditionIllustrations {
        guard let id = Int(item.id), id > 0, String(id) == item.id else { throw OPDSFailure.badFeed }
        try Task.checkCancellation()
        let url = Flibusta.base.appendingPathComponent("b/\(id)/read")
        var preview = request(url,timeout:10)
        preview.setValue("text/html",forHTTPHeaderField:"Accept")
        let (bytes,response) = try await previews.bytes(for:preview,delegate:PreviewTransfer())
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == url, http.mimeType == "text/html" else { throw OPDSFailure.unavailable }
        var probe = IllustrationProbe(item)
        for try await byte in bytes {
            if probe.count % 1024 == 0 { try Task.checkCancellation() }
            if let result = probe.read(byte) { return result }
        }
        return .inconclusive
    }

    private static func readPage(_ url:URL) async throws -> OPDSPage {
        let path = url.pathComponents
        if url.path == "/g" {
            let group = URLComponents(url:url,resolvingAgainstBaseURL:false)?
                .queryItems?.first(where:{ $0.name == "group" })?.value
            let html = try await listHTML(Flibusta.genres)
            return try CatalogDates.genres(html,group:group)
        }
        if url.path == "/booksearch" {
            // Retry a transient connection problem once without changing the route.
            let html:String
            do { html = try await listHTML(url,timeout:10) }
            catch {
                try Task.checkCancellation()
                guard OPDSResponseError.canRetry(error) else { throw error }
                html = try await listHTML(url,timeout:16)
            }
            return try CatalogDates.webSearch(html,from:url)
        }
        if path.count == 3 && path[1] == "g" {
            return try CatalogDates.books(try await listHTML(url),from:url)
        }
        if url.path == "/new" || (path.count == 3 && ["a","s"].contains(path[1]) && Flibusta.validID(path[2])) {
            let html = try await listHTML(url,limit:4_000_000,timeout:22)
            return try CatalogDates.webList(html,from:url)
        }
        throw OPDSFailure.badFeed
    }

    static func preview(_ url:URL) async -> OPDSPage? {
        if let page = await pages.get(url) { return page }
        return await snapshots.snapshot(url)
    }

    static func suggestions(_ query:String, scope:Flibusta.Scope) async -> OPDSPage? {
        guard let url = Flibusta.search(query,scope:scope), await pages.get(url) == nil else { return nil }
        let result = await pages.suggestions(query,scope:scope)
        return result.books.isEmpty && result.authors.isEmpty ? nil : result
    }

    static func page(_ url:URL, refresh:Bool = false) async throws -> OPDSPage {
        guard Flibusta.trusted(url) else { throw OPDSFailure.unavailable }
        try Task.checkCancellation()
        if !refresh, let saved = await pages.get(url) { return saved }
        let page = try await readPage(url)
        try Task.checkCancellation()
        await pages.put(page,for:url)
        await snapshots.remember(page,for:url)
        return page
    }

    static func search(_ query: String, scope: Flibusta.Scope) async throws -> OPDSPage {
        guard let url = Flibusta.search(query,scope:scope) else { throw OPDSFailure.badFeed }
        return try await page(url)
    }

    static func download(_ item:OPDSBook, format:OPDSFormat, folder:URL,
                         progress:@escaping @Sendable (OPDSProgress)->Void) async throws -> URL {
        guard let url = item.directFile(format) else { throw OPDSFailure.wrongFile }
        let partial = folder.appendingPathComponent("payload.part")
        defer { try? FileManager.default.removeItem(at:partial) }
        var fileRequest = request(url,timeout:40)
        fileRequest.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        let data = try await site.load(fileRequest,limit:format.limit,to:partial,progress:progress)
        try Task.checkCancellation()
        let file = try format.document(data)
        try Task.checkCancellation()
        let title = item.title.components(separatedBy:CharacterSet(charactersIn:"/\\:").union(.controlCharacters))
            .joined(separator:" ").trimmingCharacters(in:CharacterSet(charactersIn:". "))
        let stem = String(title.prefix(48))
        let output = folder.appendingPathComponent(stem.isEmpty || stem.utf8.count > 160 ? "InkMind" : stem)
            .appendingPathExtension(format.rawValue)
        // Do not write a second copy of an EPUB/PDF that is already on disk.
        if format == .epub || format == .docx || !data.starts(with:[0x50,0x4b,3,4]) {
            try FileManager.default.moveItem(at:partial,to:output)
        } else {
            try file.write(to:output,options:.atomic)
        }
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:output.path)
        #endif
        return output
    }
}
