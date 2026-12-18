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
        request.setValue("InkMind/0.5.10 (iPad; OPDS)",forHTTPHeaderField:"User-Agent")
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

    static func page(_ url: URL, matching words: [String] = []) async throws -> OPDSPage {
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
