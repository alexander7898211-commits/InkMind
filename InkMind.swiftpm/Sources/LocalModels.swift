import SwiftUI
import UniformTypeIdentifiers

private final class ModelProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let size: Int64
    let report: @Sendable (Int64) -> Void
    private var last: Int64 = 0

    init(size: Int64, report: @escaping @Sendable (Int64) -> Void) {
        self.size = size
        self.report = report
    }

    // The async URLSession API returns the temporary URL directly.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData written: Int64,
                    totalBytesWritten total: Int64, totalBytesExpectedToWrite expected: Int64) {
        if total > size { downloadTask.cancel(); return }
        guard total - last >= 500_000 || total == size else { return }
        last = total
        report(total)
    }
}

@MainActor final class LocalModels: ObservableObject {
    static let shared = LocalModels()
    @Published private(set) var installed: LocalVariant?
    @Published private(set) var installing: LocalVariant?
    @Published private(set) var received: Int64 = 0
    @Published private(set) var verifying = false
    @Published private(set) var deleting = false
    @Published var issue: String?
    private var task: Task<Void, Never>?
    private var request = UUID()

    private init() {
        #if !SWIFT_PACKAGE
        installed = LocalVariant.allCases.first { FileManager.default.fileExists(atPath: $0.file.path) }
        #endif
    }

    func install(_ variant: LocalVariant, from input: URL? = nil) {
        guard installed == nil, installing == nil, !deleting else { return }
        issue = nil
        received = 0
        verifying = false
        installing = variant
        let id = UUID()
        request = id
        task = Task {
            defer { installing = nil; verifying = false; task = nil }
            do {
                var folder = LocalVariant.folder
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try folder.setResourceValues(values)
                if let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                    .volumeAvailableCapacityForImportantUsage, free < variant.bytes + 80_000_000 {
                    throw LocalIssue.space
                }
                let tmp = folder.appendingPathComponent("install.partial")
                if FileManager.default.fileExists(atPath: tmp.path) { try FileManager.default.removeItem(at: tmp) }
                defer { try? FileManager.default.removeItem(at: tmp) }

                if let input {
                    try await Self.copy(input, to: tmp, size: variant.bytes) { total in
                        Task { @MainActor in if self.request == id { self.received = total } }
                    }
                } else {
                    let progress = ModelProgress(size: variant.bytes) { total in
                        Task { @MainActor in if self.request == id { self.received = total } }
                    }
                    let config = URLSessionConfiguration.ephemeral
                    config.urlCache = nil
                    config.httpCookieStorage = nil
                    config.urlCredentialStorage = nil
                    let session = URLSession(configuration: config)
                    defer { session.invalidateAndCancel() }
                    let (file, response) = try await session.download(for: URLRequest(url: variant.source), delegate: progress)
                    defer { try? FileManager.default.removeItem(at: file) }
                    guard let http = response as? HTTPURLResponse, http.url?.scheme == "https" else { throw LocalIssue.damaged }
                    guard http.statusCode == 200 else { throw LocalIssue.download(http.statusCode) }
                    try Task.checkCancellation()
                    try FileManager.default.moveItem(at: file, to: tmp)
                }
                verifying = true
                try await Self.verify(tmp, model: variant)
                try Task.checkCancellation()
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                       ofItemAtPath: tmp.path)
                try FileManager.default.moveItem(at: tmp, to: variant.file)
                installed = variant
            } catch {
                if !Task.isCancelled {
                    issue = error is URLError ? "Не удалось скачать модель. Проверьте сеть или выберите проверенный файл GGUF." : error.localizedDescription
                }
            }
        }
    }

    nonisolated private static func verify(_ url: URL, model: LocalVariant) async throws {
        try LocalVariant.verify(url, size: model.bytes, sha: model.digest, cancelled: { Task.isCancelled })
    }

    nonisolated private static func copy(_ source: URL, to destination: URL, size: Int64,
                                         report: @Sendable (Int64) -> Void) async throws {
        let granted = source.startAccessingSecurityScopedResource()
        defer { if granted { source.stopAccessingSecurityScopedResource() } }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try Data().write(to: destination, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var count: Int64 = 0
        while let data = try autoreleasepool(invoking: { try input.read(upToCount: 1_048_576) }), !data.isEmpty {
            try Task.checkCancellation()
            count += Int64(data.count)
            guard count <= size else { throw LocalIssue.damaged }
            try output.write(contentsOf: data)
            report(count)
        }
    }

    func cancel() { task?.cancel() }

    func remove() {
        guard let model = installed, !deleting, installing == nil else { return }
        deleting = true
        installed = nil
        issue = nil
        ModelLifetime.shared.invalidate()
        Task {
            defer { deleting = false }
            await LocalRuntime.shared.unload()
            do {
                if FileManager.default.fileExists(atPath: model.file.path) {
                    try FileManager.default.removeItem(at: model.file)
                }
            } catch { installed = model; issue = error.localizedDescription }
        }
    }
}

struct InferenceSettings: View {
    @Binding var mode: InferenceMode
    @ObservedObject private var models = LocalModels.shared
    @State private var choice = LocalVariant.newer
    @State private var confirming = false
    @State private var importing = false
    @State private var testing = false
    @State private var testReply = ""

    var body: some View {
        #if !SWIFT_PACKAGE
        Section {
            Picker("Режим ИИ", selection: $mode) {
                ForEach(InferenceMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
        } header: { Text("Где отвечает ИИ") } footer: { Text(mode.description) }

        if mode == .local || mode == .automatic || models.installed != nil || models.installing != nil || models.deleting {
            modelSection
        }
        #else
        Picker("Режим ИИ", selection: $mode) {
            Text("Серверный").tag(InferenceMode.cloud)
            Text("Выкл.").tag(InferenceMode.disabled)
        }.pickerStyle(.segmented)
        Text("Локальная модель доступна в версии InkMind для установки через IPA.")
        #endif
    }

    private var modelSection: some View {
        Section {
            if models.deleting {
                ProgressView("Удаление модели")
            } else if let model = models.installed {
                Label(model.rawValue + " · " + model.size, systemImage: "checkmark.circle")
                if mode != .disabled {
                    if testing { ProgressView("Проверяю на iPad…") }
                    else { Button("Проверить без облака") { check(model) } }
                }
                if !testReply.isEmpty { Text(testReply).font(.subheadline) }
                Button("Удалить модель с iPad", role: .destructive) { confirming = true }
                    .disabled(testing)
                    .confirmationDialog("Удалить \(model.rawValue) и освободить \(model.size)?",
                                        isPresented: $confirming, titleVisibility: .visible) {
                        Button("Удалить модель", role: .destructive) { testReply = ""; models.remove() }
                        Button("Отмена", role: .cancel) {}
                    } message: { Text("Книги, ответы и ключи останутся. В локальном режиме новые запросы будут ждать установки модели.") }
            } else if let model = models.installing {
                if models.verifying { ProgressView("Проверяю файл модели…") }
                else {
                    ProgressView(value: Double(models.received), total: Double(model.bytes)) {
                        Text(model.rawValue + " · \(models.received / 1_000_000) из " + model.size)
                    }
                }
                Button("Отменить загрузку", role: .cancel) { models.cancel() }
            } else {
                Picker("Модель", selection: $choice) {
                    ForEach(LocalVariant.allCases, id: \.self) { model in
                        Text(model.rawValue + " · " + model.size).tag(model)
                    }
                }.onChange(of: choice) { _, _ in models.issue = nil }
                Button { models.install(choice) } label: {
                    Label("Скачать модель · " + choice.size, systemImage: "arrow.down.circle")
                }
                DisclosureGroup("Установить через «Файлы»") {
                    Text("Подойдёт только \(choice.source.lastPathComponent) из указанной сборки. InkMind проверит его перед установкой.").font(.footnote)
                    Link("Открыть файл на Hugging Face", destination: choice.source)
                    Button("Выбрать файл GGUF") { importing = true }
                }
            }
            if let issue = models.issue { Text(issue).font(.footnote).foregroundStyle(.red) }
        } header: { Text("Модель на iPad") } footer: {
            Text("Qwen · Q4_K_M от bartowski · Apache 2.0. Для загрузки лучше Wi-Fi. Хранится одна модель. Для смены удалите текущую. Локальный ИИ может ошибаться, особенно при переводе и объяснении редких слов.")
        }.fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do { models.install(choice, from: try result.get()) }
            catch { models.issue = error.localizedDescription }
        }
    }

    private func check(_ model: LocalVariant) {
        testing = true
        testReply = ""
        let passage = Passage(range: NSRange(location: 0, length: 0),
                              text: "Утром Ольга пришла на вокзал. Поезд отменили из-за снега. Она вернула билет и уехала домой.",
                              context: "", action: .explain)
        let query = Inquiry(provider: .router, model: "", passage: passage, question: "Почему отменили поезд?",
                            previous: "", detailed: false)
        Task { @MainActor in
            defer { testing = false }
            do {
                let result = try await LocalRuntime.shared.answer(query, using: model,
                    generation: ModelLifetime.shared.current, preview: { _ in })
                testReply = "Почему отменили поезд?\n" + result
            } catch { testReply = error.localizedDescription }
        }
    }
}
