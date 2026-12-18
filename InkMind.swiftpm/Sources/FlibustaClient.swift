import Foundation

// The catalogue redirects book files to its converter. Keep the same HTTPS policy on every hop.
private final class OPDSTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let limit: Int
    init(limit: Int) { self.limit = limit }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(Flibusta.trusted) == true ? request : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > Int64(limit) || totalBytesExpectedToWrite > Int64(limit) { downloadTask.cancel() }
    }

    // download(for:delegate:) delivers the temporary URL to the awaiting caller.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

enum FlibustaClient {
    // The preview has a fixed HTML address. Never follow it to a file or converter.
    private final class PreviewTransfer: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForResource = 180
        return URLSession(configuration:config)
    }()

    static func fetch(_ url: URL, limit: Int, timeout: Double = 25) async throws -> Data {
        guard Flibusta.trusted(url) else { throw OPDSFailure.unavailable }
        try Task.checkCancellation()
        var request = URLRequest(url:url,timeoutInterval:timeout)
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "iPad"
        request.setValue("InkMind/\(version) (iPad; OPDS)",forHTTPHeaderField:"User-Agent")
        let download: (URL, URLResponse)
        do {
            download = try await session.download(for:request,delegate:OPDSTransfer(limit:limit))
        } catch let error as URLError where error.code == .cancelled && !Task.isCancelled {
            throw OPDSFailure.tooLarge
        }
        let (file,response) = download
        defer { try? FileManager.default.removeItem(at:file) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let final = http.url, Flibusta.trusted(final) else { throw OPDSFailure.unavailable }
        let size = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size <= limit else { throw OPDSFailure.tooLarge }
        guard size > 0 else { throw OPDSFailure.unavailable }
        return try Data(contentsOf:file,options:.mappedIfSafe)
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
        var request = URLRequest(url:url,timeoutInterval:10)
        request.setValue("text/html",forHTTPHeaderField:"Accept")
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "iPad"
        request.setValue("InkMind/\(version) (iPad; OPDS)",forHTTPHeaderField:"User-Agent")
        let (bytes,response) = try await session.bytes(for:request,delegate:PreviewTransfer())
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

    private static func newPage(_ url:URL, number:Int) async throws -> OPDSPage {
        // OPDS returns 20 items and the HTML date index 50. Match IDs even if a new
        // edition appears in between requests. An unavailable index is optional.
        let offset = number * 20
        async let days = dates(offset / 50)
        let bytes = try await fetch(url,limit:3_000_000)
        var page = try OPDSParser.parse(bytes,from:url)
        var index = await days
        if offset % 50 + page.books.count > 50 {
            let extra = await dates(offset / 50 + 1)
            index.merge(extra,uniquingKeysWith:{ current,_ in current })
        }
        try Task.checkCancellation()
        for i in page.books.indices {
            let id = page.books[i].id
            page.books[i].addedDay = index[id]
        }
        return page
    }

    static func page(_ url: URL, matching words: [String] = []) async throws -> OPDSPage {
        guard Flibusta.trusted(url) else { throw OPDSFailure.unavailable }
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
        if path.count >= 5, path[1] == "opds", path[2] == "new", path[4] == "new",
           let number = Int(path[3]), (0...10000).contains(number) {
            return try await newPage(url,number:number)
        }
        let bytes = try await fetch(url,limit:3_000_000)
        var page = try OPDSParser.parse(bytes,from:url)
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
        // This endpoint expects one surname. Try both name orders, then match the full name locally.
        var results = OPDSPage()
        let candidates = [words.last!,words[0]].sorted { $0.count > $1.count }
        for word in candidates {
            guard let endpoint = Flibusta.search(word,scope:.authors) else { continue }
            let matches = try await page(endpoint,matching:words)
            if !matches.authors.isEmpty { return matches }
            if results.next == nil { results = matches }
            if candidates[0] == candidates[1] { break }
        }
        return results
    }

    static func download(_ item: OPDSBook, format: OPDSFormat, folder: URL) async throws -> URL {
        guard let url = item.links[format] else { throw OPDSFailure.wrongFile }
        let data = try await fetch(url,limit:format.limit,timeout:75)
        let file = try format.document(data)
        try Task.checkCancellation()
        let title = item.title.components(separatedBy:CharacterSet(charactersIn:"/\\:").union(.controlCharacters))
            .joined(separator:" ").trimmingCharacters(in:CharacterSet(charactersIn:". "))
        let stem = String(title.prefix(48))
        let output = folder.appendingPathComponent(stem.isEmpty || stem.utf8.count > 160 ? "InkMind" : stem)
            .appendingPathExtension(format.rawValue)
        #if os(iOS)
        try file.write(to:output,options:[.atomic,.completeFileProtection])
        #else
        try file.write(to:output,options:.atomic)
        #endif
        return output
    }
}
