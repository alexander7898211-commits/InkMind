import Foundation
import Network
import os

// Changing the generation interrupts native work even while the actor is decoding.
final class ModelLifetime: @unchecked Sendable {
    static let shared = ModelLifetime()
    private let lock = NSLock()
    private var generation = 0

    var current: Int { lock.withLock { generation } }
    func invalidate() {
        lock.withLock { generation &+= 1 }
        Task { await LocalRuntime.shared.unload() }
    }
}

actor LocalRuntime {
    static let shared = LocalRuntime()
    #if !SWIFT_PACKAGE
    private var engine: IMLocalEngine?
    #endif
    private var loaded: LocalVariant?
    private var releaseTask: Task<Void, Never>?

    func unload() {
        releaseTask?.cancel()
        releaseTask = nil
        #if !SWIFT_PACKAGE
        engine = nil
        #endif
        loaded = nil
    }

    private func releaseAfterIdle() {
        releaseTask?.cancel()
        releaseTask = Task {
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            if !Task.isCancelled { unload() }
        }
    }

    // Synchronous work stays on this actor, never the main actor. Only the weights
    // survive one query. A fresh decoder is created for every independent prompt.
    func answer(_ query: Inquiry, using model: LocalVariant, generation: Int,
                preview: @escaping @Sendable (String) -> Void) throws -> String {
        #if SWIFT_PACKAGE
        throw LocalIssue.missing
        #else
        let stopped = { Task.isCancelled || generation != ModelLifetime.shared.current }
        try Task.checkCancellation()
        guard !stopped() else { throw LocalIssue.interrupted }
        releaseTask?.cancel()
        if loaded != model || engine == nil {
            unload()
            guard os_proc_available_memory() > Int(model.bytes) + 145_000_000 else { throw LocalIssue.memory }
            guard FileManager.default.fileExists(atPath: model.file.path) else { throw LocalIssue.missing }
            try LocalVariant.verify(model.file, size: model.bytes, sha: model.digest, cancelled: stopped)
            guard !stopped() else { throw LocalIssue.interrupted }
            engine = IMOpenModel(model.file.path)
            loaded = model
        }
        guard let engine else { throw LocalIssue.inference }
        defer {
            if stopped() { unload() }
            else { releaseAfterIdle() }
        }

        func complete(_ prompt: String, limit: Int32, stream: Bool) throws -> String {
            try Task.checkCancellation()
            guard !stopped() else { throw LocalIssue.interrupted }
            guard os_proc_available_memory() > 115_000_000 else { throw LocalIssue.memory }
            var status: Int32 = 0
            let raw = IMComplete(engine, prompt, limit, stopped, { value in
                if stream { preview(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }, &status)
            try Task.checkCancellation()
            guard !stopped() else { throw LocalIssue.interrupted }
            if status == 1 { throw LocalIssue.tooLong }
            guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { throw LocalIssue.inference }
            if status == 2 { return text + "…" }
            return text
        }

        // Reduce long analysis blocks in bounded groups, keeping all parts in order.
        var text = query.passage.text
        if query.passage.action == .summarize && !query.standalone && query.previous.isEmpty {
            while text.utf16.count > 2400 {
                let pieces = ReadingMaterial.chunks(text, limit: 2200)
                guard pieces.count > 1 else { throw LocalIssue.tooLong }
                let notes = try pieces.map { piece in
                    let prompt = query.localPrompt(text: piece, task: "Сожми до двух предложений. Учти задачу читателя. " + query.question)
                    return String(try complete(prompt, limit: 112, stream: false).prefix(420))
                }
                let shorter = notes.joined(separator: "\n")
                guard shorter.utf16.count < text.utf16.count else { throw LocalIssue.tooLong }
                text = shorter
            }
        }
        return try complete(query.localPrompt(text: text), limit: query.detailed ? 288 : 160, stream: true)
        #endif
    }
}

@MainActor private final class ConnectionState {
    static let shared = ConnectionState()
    private let monitor = NWPathMonitor()
    private(set) var offline = false
    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status == .unsatisfied
            Task { @MainActor in self?.offline = offline }
        }
        monitor.start(queue: DispatchQueue(label: "app.inkmind.path"))
    }
}

@MainActor final class AIService {
    private var streaming = true

    func run(_ candidates: [Inquiry], mode: InferenceMode, cached: (String) -> String? = { _ in nil },
             onLocal: () -> Void = {}, preview: @escaping @MainActor (String) -> Void) async throws -> InferenceReply {
        defer { streaming = false }
        guard InferenceMode.enabled else { throw LocalIssue.disabled }
        let model = LocalModels.shared.installed
        let automatic = mode == .automatic && model != nil
        let offline = automatic && ConnectionState.shared.offline
        let generation = ModelLifetime.shared.current
        return try await InferenceRouter.run(candidates, mode: mode, local: model, offline: offline, key: Vault.read,
            send: { query, token in
                guard InferenceMode.selected != .local && InferenceMode.enabled else { throw CancellationError() }
                return try await query.ask(token: token, timeout: automatic ? 12 : 40) { value in
                    if !Task.isCancelled { preview(value) }
                }
            }, generate: { query, model in
                onLocal()
                preview("")
                if let hit = cached(query.localKey(model)) { return hit }
                return try await LocalRuntime.shared.answer(query, using: model, generation: generation) { value in
                    Task { @MainActor [weak self] in
                        if self?.streaming == true && !value.isEmpty { preview(value) }
                    }
                }
            })
    }
}
