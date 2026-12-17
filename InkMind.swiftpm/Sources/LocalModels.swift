import SwiftUI
import UniformTypeIdentifiers

extension LocalVariant {
    var partial: URL { Self.folder.appendingPathComponent(digest + ".part") }
}

@MainActor final class LocalModels: ObservableObject {
    static let shared = LocalModels()
    @Published private(set) var installed: LocalVariant?
    @Published private(set) var installing: LocalVariant?
    @Published private(set) var received: Int64 = 0
    @Published private(set) var transfer = ""
    @Published private(set) var paused: [LocalVariant: Int64] = [:]
    @Published private(set) var verifying = false
    @Published private(set) var deleting = false
    @Published var issue: String?
    private var task: Task<Void, Never>?
    private var request = UUID()

    private init() {
        #if !SWIFT_PACKAGE
        reloadPartial()
        installed = LocalVariant.allCases.first { FileManager.default.fileExists(atPath: $0.file.path) }
        #endif
    }

    private func reloadPartial() {
        paused = Dictionary(uniqueKeysWithValues: LocalVariant.allCases.map { ($0, ModelTransfer.length($0.partial)) })
    }

    func discard(_ variant: LocalVariant) {
        guard installing == nil else { return }
        do {
            try FileManager.default.removeItem(at: variant.partial)
            issue = nil
        } catch { issue = error.localizedDescription }
        reloadPartial()
    }

    func install(_ variant: LocalVariant, from input: URL? = nil, source: ModelSource = .automatic) {
        guard installed == nil, installing == nil, !deleting else { return }
        issue = nil
        received = input == nil ? ModelTransfer.length(variant.partial) : 0
        transfer = input == nil ? "Подключение к серверу" : "Копирование"
        verifying = false
        installing = variant
        let id = UUID()
        request = id
        task = Task {
            defer {
                request = UUID()
                installing = nil
                verifying = false
                task = nil
                reloadPartial()
            }
            do {
                var folder = LocalVariant.folder
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try folder.setResourceValues(values)
                if let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                    .volumeAvailableCapacityForImportantUsage, free < variant.bytes - received + 80_000_000 {
                    throw LocalIssue.space
                }
                let temporary = folder.appendingPathComponent("install.partial")
                let file = input == nil ? variant.partial : temporary
                if FileManager.default.fileExists(atPath: temporary.path) { try FileManager.default.removeItem(at: temporary) }
                defer { if input != nil { try? FileManager.default.removeItem(at: temporary) } }

                if let input {
                    try await Self.copy(input, to: file, size: variant.bytes) { total in
                        Task { @MainActor in if self.request == id { self.received = total } }
                    }
                    verifying = true
                    try await Self.verify(file, model: variant)
                } else {
                    try await ModelTransfer.fetch(variant, source: source, to: file) { update in
                        Task { @MainActor in
                            guard self.request == id else { return }
                            self.transfer = update.source.rawValue + " · " + update.stage
                            self.received = update.received
                            self.verifying = update.stage == "Проверка SHA-256"
                        }
                    }
                }
                try Task.checkCancellation()
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                       ofItemAtPath: file.path)
                try FileManager.default.moveItem(at: file, to: variant.file)
                installed = variant
                for other in LocalVariant.allCases { try? FileManager.default.removeItem(at: other.partial) }
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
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
    @AppStorage("modelDownloadSource") private var modelSource = ModelSource.automatic
    @AppStorage("modelDownloadChoice") private var choice = LocalVariant.newer
    private var remaining: Int64 { models.paused[choice] ?? 0 }
    private func amount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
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
                    VStack(alignment: .leading, spacing: 8) {
                        Text(models.transfer).font(.subheadline)
                        ProgressView(value: Double(models.received), total: Double(model.bytes))
                        if models.received > 0 {
                            Text("\(amount(models.received)) из \(model.size) · \(Int(100 * models.received / model.bytes)) %")
                                .font(.footnote.monospacedDigit())
                        }
                        Text("Оставьте InkMind открытым. При обрыве связи загрузку можно продолжить.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button(models.verifying ? "Отменить проверку" : "Приостановить") { models.cancel() }
            } else {
                Picker("Модель", selection: $choice) {
                    ForEach(LocalVariant.allCases, id: \.self) { model in
                        Text(model.rawValue + " · " + model.size).tag(model)
                    }
                }.onChange(of: choice) { _, _ in models.issue = nil }
                Picker("Сервер загрузки", selection: $modelSource) {
                    ForEach(ModelSource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if modelSource == .automatic {
                    Text("Сначала Hugging Face. Если он не отвечает, InkMind попробует ModelScope.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button { models.install(choice, source: modelSource) } label: {
                    Label(remaining > 0 ? "Продолжить · " + amount(remaining) + " из " + choice.size : "Скачать модель · " + choice.size,
                          systemImage: "arrow.down.circle")
                }
                if remaining > 0 {
                    Button("Удалить незавершённую загрузку", role: .destructive) { models.discard(choice) }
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
