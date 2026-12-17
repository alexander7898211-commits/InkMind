import Foundation

enum ModelSource: String, CaseIterable {
    case automatic = "Авто", huggingFace = "Hugging Face", modelScope = "ModelScope"

    var order: [Self] {
        self == .automatic ? [.huggingFace, .modelScope] : [self]
    }

    func url(for variant: LocalVariant) -> URL {
        if self == .modelScope {
            return URL(string: variant == .newer
                ? "https://modelscope.cn/models/bartowski/Qwen_Qwen3.5-0.8B-GGUF/resolve/master/Qwen_Qwen3.5-0.8B-Q4_K_M.gguf"
                : "https://modelscope.cn/models/bartowski/Qwen_Qwen3-0.6B-GGUF/resolve/master/Qwen_Qwen3-0.6B-Q4_K_M.gguf")!
        }
        return variant.source.appending(queryItems: [URLQueryItem(name: "download", value: "true")])
    }
}

struct TransferUpdate: Sendable {
    let source: ModelSource
    let received: Int64
    let stage: String
}

enum TransferProblem: LocalizedError {
    case https, resume, incomplete, status(Int), unavailable(String), storage
    var errorDescription: String? {
        switch self {
        case .https: return "Сервер не подтвердил защищённое соединение."
        case .resume: return "Сервер не подтвердил позицию для докачки."
        case .incomplete: return "Передача прервалась до конца файла."
        case .status(let code): return "Сервер вернул код \(code)."
        case .unavailable(let message): return message
        case .storage: return "Не удалось записать файл. Проверьте свободное место на iPad."
        }
    }

    static func describe(_ error: Error) -> String {
        guard let network = error as? URLError else { return error.localizedDescription }
        let detail: String
        switch network.code {
        case .timedOut: detail = "Сервер не передаёт данные"
        case .networkConnectionLost: detail = "Соединение прервалось"
        case .cannotFindHost, .dnsLookupFailed: detail = "Не удалось найти сервер"
        case .notConnectedToInternet: detail = "Нет доступа к интернету"
        case .secureConnectionFailed, .serverCertificateUntrusted: detail = "Ошибка защищённого соединения"
        case .cannotConnectToHost: detail = "Не удалось подключиться"
        default: detail = "Ошибка сети"
        }
        return "\(detail) (\(network.errorCode))."
    }
}

enum ModelTransfer {
    // URL.resourceValues may cache the size from before the first write.
    // Stat the path again for each resume, verification and progress check.
    private static func currentSize(_ file: URL) throws -> Int64 {
        let values = try FileManager.default.attributesOfItem(atPath: file.path)
        guard let bytes = values[.size] as? NSNumber else { throw TransferProblem.storage }
        return bytes.int64Value
    }

    static func length(_ file: URL) -> Int64 {
        (try? currentSize(file)) ?? 0
    }

    static func check(_ response: HTTPURLResponse, offset: Int64, size: Int64) throws {
        guard response.url?.scheme == "https" else { throw TransferProblem.https }
        switch response.statusCode {
        case 200:
            guard offset == 0 else { throw TransferProblem.resume }
        case 206:
            let range = response.value(forHTTPHeaderField: "Content-Range")?.lowercased()
            guard range == "bytes \(offset)-\(size - 1)/\(size)" else { throw TransferProblem.resume }
        default: throw TransferProblem.status(response.statusCode)
        }
        if response.expectedContentLength >= 0 && response.expectedContentLength != size - offset {
            throw TransferProblem.incomplete
        }
    }

    static func fetch(_ variant: LocalVariant, source: ModelSource, to file: URL,
                      report: @escaping @Sendable (TransferUpdate) -> Void) async throws {
        var problems = [String]()
        let manager = FileManager.default
        if !manager.fileExists(atPath: file.path) { try Data().write(to: file, options: .withoutOverwriting) }
        for server in source.order {
            try Task.checkCancellation()
            var offset = try currentSize(file)
            if offset > variant.bytes || (offset > 0 && offset < 4) {
                try Data().write(to: file, options: .atomic)
                offset = 0
            }
            do {
                if offset < variant.bytes {
                    let stream = ModelStream(server: server, size: variant.bytes, offset: offset, report: report)
                    try await stream.receive(server.url(for: variant), into: file)
                }
                try Task.checkCancellation()
                let count = try currentSize(file)
                guard count == variant.bytes else { throw TransferProblem.incomplete }
                report(TransferUpdate(source: server, received: count, stage: "Проверка SHA-256"))
                try LocalVariant.verify(file, size: variant.bytes, sha: variant.digest, cancelled: { Task.isCancelled })
                return
            } catch {
                try Task.checkCancellation()
                if case TransferProblem.storage = error { throw error }
                if case LocalIssue.damaged = error {
                    try Data().write(to: file, options: .atomic)
                }
                problems.append(server.rawValue + " — " + TransferProblem.describe(error))
            }
        }
        throw TransferProblem.unavailable(problems.joined(separator: "\n"))
    }
}

// URLSession delivers response, data and completion serially. Only the cancellation
// handler runs concurrently and it touches just the protected handle to the task.
private final class ModelStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let server: ModelSource
    private let size: Int64
    private let offset: Int64
    private let report: @Sendable (TransferUpdate) -> Void
    private let lock = NSLock()
    private var active: URLSessionDataTask?
    private var cancelled = false
    private var destination: FileHandle?
    private var completion: CheckedContinuation<Void, Error>?
    private var failure: Error?
    private var accepted = false
    private var written: Int64
    private var lastUpdate: TimeInterval = 0
    private var header = Data()

    init(server: ModelSource, size: Int64, offset: Int64, report: @escaping @Sendable (TransferUpdate) -> Void) {
        self.server = server
        self.size = size
        self.offset = offset
        self.report = report
        written = offset
    }

    private func notify(_ stage: String) {
        report(TransferUpdate(source: server, received: written, stage: stage))
    }

    private func prepare(_ request: URLRequest) -> URLRequest {
        var request = request
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
        request.timeoutInterval = 18
        return request
    }

    func receive(_ url: URL, into file: URL) async throws {
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        guard try output.seekToEnd() == UInt64(offset) else { throw TransferProblem.storage }
        destination = output
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 7200
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        notify("Подключение")
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
                let task = session.dataTask(with: prepare(URLRequest(url: url)))
                completion = reply
                let stop = lock.withLock {
                    active = task
                    return cancelled
                }
                if stop { task.cancel() } else { task.resume() }
            }
        }, onCancel: {
            let task = self.lock.withLock {
                self.cancelled = true
                return self.active
            }
            task?.cancel()
        })
        try Task.checkCancellation()
        try output.synchronize()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard request.url?.scheme == "https" else {
            failure = TransferProblem.https
            completionHandler(nil)
            return
        }
        notify("Ожидание файла")
        completionHandler(prepare(request))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw TransferProblem.https }
            try ModelTransfer.check(http, offset: offset, size: size)
            accepted = true
            notify(offset > 0 ? "Докачка" : "Загрузка")
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard accepted, failure == nil, !data.isEmpty, let destination else { return }
        guard Int64(data.count) <= size - written else {
            failure = LocalIssue.damaged
            dataTask.cancel()
            return
        }
        if written < 4 {
            header.append(data.prefix(4 - header.count))
            guard Data("GGUF".utf8).starts(with: header) else {
                failure = LocalIssue.damaged
                dataTask.cancel()
                return
            }
        }
        do { try destination.write(contentsOf: data) }
        catch { failure = TransferProblem.storage; dataTask.cancel(); return }
        written += Int64(data.count)
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastUpdate >= 0.2 || written == size {
            lastUpdate = now
            notify(offset > 0 ? "Докачка" : "Загрузка")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.withLock { active = nil }
        let reply = completion
        completion = nil
        if let problem = failure ?? error { reply?.resume(throwing: problem) }
        else if !accepted || written != size { reply?.resume(throwing: TransferProblem.incomplete) }
        else { reply?.resume() }
    }
}
