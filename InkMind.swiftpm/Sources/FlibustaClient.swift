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

// Keep reusable connections per kind of work. A burst of thumbnails cannot occupy
// the catalogue's task slots, and small responses do not need a temporary file.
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
              progress:(@Sendable (OPDSProgress)->Void)? = nil) async throws -> Data {
        guard let url = request.url, Flibusta.trusted(url), limit > 0 else { throw OPDSFailure.unavailable }
        try Task.checkCancellation()
        let task = session.dataTask(with:request)
        task.priority = file != nil ? URLSessionTask.highPriority : URLSessionTask.defaultPriority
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

// Parsed results live only in memory. Filter author names on a copy so a cached
// surname query cannot hide matches for another name.
actor OPDSPageCache {
    private var entries = [URL:(time:TimeInterval,page:OPDSPage)]()
    private let capacity = 20

    func get(_ url:URL, now:TimeInterval = ProcessInfo.processInfo.systemUptime) -> OPDSPage? {
        guard let entry = entries[url] else { return nil }
        let ttl:TimeInterval = url.path.hasPrefix("/opds/new") ? 45 : 240
        guard now - entry.time < ttl else { entries[url] = nil; return nil }
        return entry.page
    }

    func put(_ page:OPDSPage, for url:URL, now:TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard page.books.count <= 80, page.authors.count <= 200, page.sections.count <= 300,
              !page.books.isEmpty || !page.authors.isEmpty || !page.sections.isEmpty else { return }
        if entries[url] == nil, entries.count >= capacity,
           let oldest = entries.min(by:{ $0.value.time < $1.value.time }) { entries[oldest.key] = nil }
        entries[url] = (now,page)
    }
}

enum FlibustaClient {
    // The preview has a fixed HTML address. Never follow it to a file or converter.
    private final class PreviewTransfer: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private static let catalog = OPDSChannel(connections:3,timeout:32)
    private static let searchChannel = OPDSChannel(connections:2,timeout:25)
    private static let covers = OPDSChannel(connections:4,timeout:18)
    private static let books = OPDSChannel(connections:1,timeout:600)
    private static let pages = OPDSPageCache()
    private static let previews:URLSession = {
        let config = URLSessionConfiguration.ephemeral
        OPDSChannel.configure(config,connections:1,timeout:12)
        return URLSession(configuration:config)
    }()
    private static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "iPad"
        return "InkMind/\(version) (iPad; OPDS)"
    }()
    private static func request(_ url:URL, timeout:Double) -> URLRequest {
        var request = URLRequest(url:url,timeoutInterval:timeout)
        request.setValue(userAgent,forHTTPHeaderField:"User-Agent")
        return request
    }

    static func artwork(_ url:URL) async throws -> Data {
        try await covers.load(request(url,timeout:12),limit:4_000_000)
    }

    static func fetch(_ url:URL, limit:Int, timeout:Double = 20) async throws -> Data {
        let channel = url.path == "/opds/search" ? searchChannel : catalog
        return try await channel.load(request(url,timeout:timeout),limit:limit)
    }

    private static func listHTML(_ url:URL, timeout:Double = 16) async throws -> String {
        let data = try await fetch(url,limit:1_000_000,timeout:timeout)
        guard let html = String(data:data,encoding:.utf8) else { throw OPDSFailure.badFeed }
        return html
    }

    static func details(_ item:OPDSBook) async throws -> OPDSBook {
        guard item.needsDetails else { return item }
        guard let id = Int(item.id), id > 0 else { throw OPDSFailure.badFeed }
        let html = try await listHTML(Flibusta.base.appendingPathComponent("b/\(id)"))
        return try CatalogDates.details(html,for:item)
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

    private static func dates(_ number:Int) async -> [String:String] {
        let path = number == 0 ? "/new" : "/new?page=\(number)"
        guard let url = Flibusta.link(path,in:Flibusta.base),
              let html = try? await listHTML(url,timeout:7) else { return [:] }
        return CatalogDates.additions(html)
    }

    // The date index is supplementary. The shop displays the OPDS page before
    // requesting this separate HTML index and only matches dates by edition ID.
    static func additionDays(_ number:Int, count:Int) async -> [String:String] {
        guard (0...10000).contains(number), count > 0 else { return [:] }
        let offset = number * 20
        async let days = dates(offset / 50)
        if offset % 50 + count > 50 {
            let extra = await dates(offset / 50 + 1)
            return await days.merging(extra,uniquingKeysWith:{ current,_ in current })
        }
        return await days
    }

    private static func readPage(_ url:URL) async throws -> OPDSPage {
        let path = url.pathComponents
        if url == Flibusta.genres {
            if let bytes = try? await fetch(url,limit:3_000_000),
               let index = try? OPDSParser.parse(bytes,from:url), !index.sections.isEmpty {
                return index
            }
            try Task.checkCancellation()
            let html = try await listHTML(Flibusta.base.appendingPathComponent("g"))
            return try CatalogDates.genres(html)
        }
        if path.count == 4, path[1] == "opds", path[2] == "genres" {
            let html = try await listHTML(Flibusta.base.appendingPathComponent("g"))
            return try CatalogDates.genres(html,group:path[3])
        }
        if path.count == 3, path[1] == "g" {
            let html = try await listHTML(url)
            return try CatalogDates.books(html,from:url)
        }
        let bytes = try await fetch(url,limit:3_000_000)
        try Task.checkCancellation()
        return try OPDSParser.parse(bytes,from:url)
    }

    static func page(_ url:URL, matching words:[String] = [], refresh:Bool = false) async throws -> OPDSPage {
        guard Flibusta.trusted(url) else { throw OPDSFailure.unavailable }
        try Task.checkCancellation()
        var page:OPDSPage
        if !refresh, let saved = await pages.get(url) { page = saved }
        else {
            page = try await readPage(url)
            try Task.checkCancellation()
            await pages.put(page,for:url)
        }
        if words.count > 1 {
            page.authors.removeAll { author in
                let name = Flibusta.normalized(author.name)
                return !words.allSatisfy { name.contains($0) }
            }
        }
        return page
    }

    static func search(_ query: String, scope: Flibusta.Scope) async throws -> OPDSPage {
        guard let url = Flibusta.search(query,scope:scope) else { throw OPDSFailure.badFeed }
        let words = Flibusta.normalized(query).components(separatedBy:" ")
        guard scope == .authors, words.count > 1 else { return try await page(url) }
        // Search both possible surnames concurrently. The first complete match
        // wins; a failed speculative query must not mask a successful one.
        let candidates = [words.last!,words[0]].sorted { $0.count > $1.count }
        return try await withThrowingTaskGroup(of:(Int,OPDSPage).self) { group in
            for (index,word) in candidates.enumerated() {
                if index > 0 && word == candidates[0] { continue }
                guard let endpoint = Flibusta.search(word,scope:.authors) else { continue }
                group.addTask { (index,try await page(endpoint,matching:words)) }
            }
            var empty: (Int,OPDSPage)?
            var failure:Error?
            while let result = await group.nextResult() {
                try Task.checkCancellation()
                switch result {
                case .success(let (index,matches)):
                    if !matches.authors.isEmpty {
                        group.cancelAll()
                        return matches
                    }
                    if empty == nil || (matches.next != nil && (empty?.1.next == nil || index == 0)) {
                        empty = (index,matches)
                    }
                case .failure(let error): failure = error
                }
            }
            if let empty, empty.1.next != nil || failure == nil { return empty.1 }
            throw failure ?? OPDSFailure.unavailable
        }
    }

    static func download(_ item:OPDSBook, format:OPDSFormat, folder:URL,
                         progress:@escaping @Sendable (OPDSProgress)->Void) async throws -> URL {
        guard let url = item.links[format] else { throw OPDSFailure.wrongFile }
        let partial = folder.appendingPathComponent("payload.part")
        defer { try? FileManager.default.removeItem(at:partial) }
        var fileRequest = request(url,timeout:40)
        fileRequest.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        let data = try await books.load(fileRequest,limit:format.limit,to:partial,progress:progress)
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
