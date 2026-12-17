import Foundation
import CryptoKit
import CoreGraphics

@MainActor func testInference() async throws {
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
