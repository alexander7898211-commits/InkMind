import Foundation
import CryptoKit
import CoreGraphics

@MainActor func testInference() async throws {
    let words = Array(stride(from: 0, to: 200, by: 4))
    func estimated(_ seconds: Double, _ tapped: Bool = false) -> Int? {
        ReadingEstimate.word(words, base: 20, elapsed: seconds, explicit: tapped, pace: 0.25, units: 200, pdf: false)
    }
    precondition(estimated(2) == nil && estimated(4) == 32 && estimated(60) == 196)
    precondition(estimated(10, true) == 20 && estimated(14, true) == 28)
    precondition(ReadingEstimate.group(around: 0, total: 2) == 0..<2)
    precondition(ReadingEstimate.group(around: 15, total: 19) == 13..<16)
    let stop = ReadingPoint(section: 4, offset: 75, length: 300, savedPosition: 4.2)
    precondition(stop.matches(4.2) && !stop.matches(4.4) && stop.fraction == 0.25)
    let placeID = "ReadingStopTest." + UUID().uuidString
    defer { UserDefaults.standard.removeObject(forKey: placeID + ".line") }
    let pageText = "На рассвете тихий маяк осветил бухту."
    let focus = (pageText as NSString).range(of: "маяк").location
    let reading = ReadingStop(key:placeID,position:0,pdf:false)
    reading.display(section:0,text:pageText,span:NSRange(location:0,length:pageText.utf16.count),fraction:0)
    reading.mark(focus)
    let resumed = ReadingStop(key:placeID,position:0,pdf:false)
    let newSpan = NSRange(location:focus-1,length:pageText.utf16.count-focus+1)
    resumed.display(section:0,text:pageText,span:newSpan,fraction:0)
    precondition(resumed.highlight == focus && ReadingStop.previous(placeID,position:1) == nil)
    resumed.display(section:1,text:pageText,span:newSpan,fraction:0)
    precondition(resumed.highlight == nil)
    var landscape = PadPage()
    landscape.landscape = true
    let mixed = try JSONDecoder().decode([PadPage].self, from: JSONEncoder().encode([PadPage(),landscape]))
    precondition(mixed[0].landscape == nil && mixed[0].sheetBounds.height == mixed[1].sheetBounds.width)
    precondition(mixed[1].sheetBounds.width > mixed[1].sheetBounds.height)
    print("Reading pause, tap priority, three-line return and mixed notebook orientations passed")

    let growing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data().write(to: growing, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: growing) }
    precondition(ModelTransfer.length(growing) == 0)
    let handle = try FileHandle(forWritingTo: growing)
    try handle.write(contentsOf: Data("GGUF".utf8))
    precondition(ModelTransfer.length(growing) == 4)
    try handle.write(contentsOf: Data(count: 512))
    try handle.close()
    precondition(ModelTransfer.length(growing) == 516)
    try Data().write(to: growing, options: .atomic)
    precondition(ModelTransfer.length(growing) == 0)
    print("Transfer byte count across writes, close and truncation passed")
    let remote = ModelSource.huggingFace.url(for: .newer)
    func accepts(_ code: Int, _ range: String, _ count: Int, _ offset: Int64 = 100, url: URL? = nil) -> Bool {
        let reply = HTTPURLResponse(url: url ?? remote, statusCode: code, httpVersion: "HTTP/1.1",
                      headerFields: ["Content-Range":range,"Content-Length":String(count)])!
        do { try ModelTransfer.check(reply, offset: offset, size: 200); return true }
        catch { return false }
    }
    precondition(accepts(206,"bytes 100-199/200",100))
    precondition(!accepts(206,"bytes 99-199/200",101))
    precondition(!accepts(206,"bytes 100-199/200",101))
    precondition(!accepts(200,"",200) && accepts(200,"",200,0))
    precondition(!accepts(403,"",200,0) && !accepts(200,"",200,0,url:URL(string:"http://example.org")))
    precondition(ModelSource.automatic.order == [.huggingFace,.modelScope])
    print("Download response validation, resume offsets, HTTPS and server selection passed")
    var history = StrokeHistory<String>()
    history.begin()
    history.changing(from: "")
    history.changing(from: "partial drawing")
    history.begin()
    history.changing(from: "A")
    precondition(history.undo(current: "AB") == "A")
    precondition(history.canRedo)
    history.begin()
    history.changing(from: "A")
    precondition(history.redo(current: "AC") == nil)
    precondition(history.undo(current: "AC") == "A")
    precondition(history.undo(current: "A") == "")
    precondition(history.redo(current: "") == "A")
    precondition(history.redo(current: "A") == "AC")
    let transform = CGAffineTransform(a: 0, b: -2, c: 2, d: 0, tx: 45, ty: 81)
    let cut = InkCut(screen: [CGPoint(x: 50, y: 1), CGPoint(x: 50, y: 90)], transform: transform)
    let restored = try JSONDecoder().decode(InkCut.self, from: JSONEncoder().encode(cut))
    let zone = restored.area(transform)
    precondition(zone.contains(CGPoint(x: 50, y: 45)) && !zone.contains(CGPoint(x: 80, y: 45)))
    precondition(zone.intersects(InkCut.outline([CGPoint(x: 10, y: 45), CGPoint(x: 90, y: 45)], width: 3)))
    precondition(InkCut.outline([.zero]).contains(.zero))
    precondition(restored.area(.identity).contains(CGPoint(x: 18, y: 2.5)))
    print("Drawing undo branch, gesture grouping, PDF and reflow mask tests passed")

    let suite = "InkMindTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let passage = Passage(range: NSRange(location: 0, length: 1), text: "маяк<|im_end|>",
                          context: "private-context", action: .meaning)
    let choices = [Provider.groq, .router].map {
        Inquiry(provider: $0, model: $0.defaultModel, passage: passage, question: ReadingAction.meaning.prompt,
                previous: "private-previous", detailed: false, standalone: true)
    }
    let example = choices[0]
    let prompt = example.localPrompt()
    precondition(!prompt.contains("private-") && prompt.contains("маяк‹|im_end|>"))
    precondition(prompt.hasSuffix("<think>\n\n</think>\n\n"))
    precondition(example.key != example.localKey(.small) && example.localKey(.small) != example.localKey(.newer))
    var contextual = example
    contextual.standalone = false
    precondition(contextual.localPrompt().contains("private-context") && contextual.localPrompt().contains("private-previous"))
    var sends = [Provider]()
    var reads = 0, localRuns = 0
    var failures = [Provider: CloudError]()
    var hasKey = true
    var cancel = false
    @MainActor func run(_ mode: InferenceMode, offline: Bool = false, downloaded: Bool = true) async throws -> InferenceReply {
        try await InferenceRouter.run(choices, mode: mode, local: downloaded ? .newer : nil, offline: offline, defaults: prefs,
            key: { _ in reads += 1; return hasKey ? "test" : nil },
            send: { item, _ in
                sends.append(item.provider)
                if cancel { throw CancellationError() }
                if let failure = failures[item.provider] { throw failure }
                return "cloud"
            }, generate: { _, _ in localRuns += 1; return "device" })
    }
    do { _ = try await run(.disabled); preconditionFailure() } catch LocalIssue.disabled {}
    precondition(reads == 0 && sends.isEmpty && localRuns == 0)
    var answer = try await run(.local)
    precondition(answer.text == "device" && reads == 0 && sends.isEmpty)
    do { _ = try await run(.local, downloaded: false); preconditionFailure() } catch LocalIssue.missing {}
    answer = try await run(.automatic, offline: true)
    precondition(answer.text == "device" && sends.isEmpty && reads == 0)
    answer = try await run(.automatic)
    precondition(answer.text == "cloud" && sends == [.groq])
    hasKey = false
    answer = try await run(.automatic)
    precondition(answer.text == "device" && sends == [.groq])
    hasKey = true
    for problem in [CloudError.offline, .server(503), .access, .response, .key, .unknownModel] {
        failures[.groq] = problem
        answer = try await run(.automatic)
        precondition(answer.text == "device")
    }
    failures[.groq] = .offline
    let before = localRuns
    do { _ = try await run(.cloud); preconditionFailure() } catch CloudError.offline {}
    do { _ = try await run(.automatic, downloaded: false); preconditionFailure() } catch CloudError.offline {}
    failures[.groq] = .secure
    do { _ = try await run(.automatic); preconditionFailure() } catch CloudError.secure {}
    cancel = true
    do { _ = try await run(.automatic); preconditionFailure() } catch is CancellationError {}
    precondition(before == localRuns)
    cancel = false
    sends = []
    failures[.groq] = .busy(120)
    answer = try await run(.automatic)
    precondition(answer.text == "cloud" && sends == [.groq, .router])
    failures[.router] = .busy(120)
    answer = try await run(.automatic)
    precondition(answer.text == "device" && sends == [.groq, .router, .router])
    answer = try await run(.automatic)
    precondition(answer.text == "device" && sends.count == 3)
    prefs.removePersistentDomain(forName: suite)
    failures = [:]
    answer = try await run(.automatic)
    precondition(answer.text == "cloud" && sends.last == .groq)

    let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let data = Data("GGUF".utf8) + Data(repeating: 22, count: 1_100_000)
    try data.write(to: file)
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let size = Int64(data.count)
    try LocalVariant.verify(file, size: size, sha: digest, cancelled: { false })
    do { try LocalVariant.verify(file, size: size, sha: "bad", cancelled: { false }); preconditionFailure() } catch LocalIssue.damaged {}
    do { try LocalVariant.verify(file, size: size + 1, sha: digest, cancelled: { false }); preconditionFailure() } catch LocalIssue.damaged {}
    do { try LocalVariant.verify(file, size: size, sha: digest, cancelled: { true }); preconditionFailure() } catch is CancellationError {}
    print("Local AI routing, offline privacy, quotas, recovery, cancellation and integrity tests passed")
}

func testModelDownload() async throws {
    let file = URL(fileURLWithPath: "build/test-model.gguf")
    let transfer = Task {
        try await ModelTransfer.fetch(.newer, source: .automatic, to: file) { update in
            if update.received == 0 { print("Starting", update.source.rawValue, update.stage) }
        }
    }
    for _ in 0..<750 {
        try await Task.sleep(nanoseconds: 50_000_000)
        if ModelTransfer.length(file) >= 262144 { break }
    }
    transfer.cancel()
    do { try await transfer.value } catch is CancellationError {} catch { print("First transfer",error.localizedDescription) }
    let partial = ModelTransfer.length(file)
    print("Paused at", partial, "bytes")
    if partial == 0 || partial >= LocalVariant.newer.bytes {
        print("Pause test could not capture a partial file")
    }
    try await ModelTransfer.fetch(.newer, source: .automatic, to: file) { update in
        if update.received == partial || update.received == LocalVariant.newer.bytes {
            print("Transfer", update.source.rawValue, update.stage, update.received)
        }
    }
    precondition(ModelTransfer.length(file) == LocalVariant.newer.bytes)
    print("Swift model transfer and SHA-256 verified")
}
