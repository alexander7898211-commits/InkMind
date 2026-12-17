import SwiftUI

/// The page observes only the replacement string. Provider, timing and controls
/// are deliberately kept out of the typeset answer.
@MainActor
final class AnswerSession: ObservableObject {
    @Published private(set) var passage: Passage?
    @Published private(set) var requestID = UUID()
    @Published private(set) var reply: String?
    @Published private(set) var error: String?
    @Published private(set) var pending = false
    @Published private(set) var noteID: UUID?
    private var question = ""
    private var previous = ""
    private var action: ReadingAction = .explain

    #if INK_CHECK && targetEnvironment(simulator)
    func sample(_ passage: Passage) {
        select(passage)
        pending = false
        reply = "астролябия — старинный прибор. С его помощью по высоте звёзд над горизонтом определяли время и широту места"
    }
    #endif

    func select(_ passage: Passage) {
        self.passage = passage
        let mode = UserDefaults.standard.string(forKey:"lookupMode").flatMap(ReadingAction.init(rawValue:))
        ask(mode ?? .explain)
    }

    func ask(_ action: ReadingAction) {
        self.action = action
        question = ""
        previous = ""
        retry()
    }

    func followUp(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !pending else { return }
        question = String(value.prefix(600))
        previous = reply ?? ""
        retry()
    }

    func close() {
        passage = nil
        retry()
    }

    func retry() {
        reply = nil
        noteID = nil
        pending = passage != nil
        requestID = UUID()
        error = nil
    }

    func fetch(_ notebook: Notebook) async {
        guard InferenceMode.enabled, let passage, pending, !Task.isCancelled else { return }
        let current = requestID
        let defaults = UserDefaults.standard
        let provider = Provider(rawValue: defaults.string(forKey: "provider") ?? "") ?? .router
        let standalone = question.isEmpty && (action == .meaning || action == .translate)
        let language = UserDefaults.standard.string(forKey:"translationLanguage") ?? "Русский"
        let prompt = action == .translate ? "Переведи выделенное. Язык перевода — \(language). Передай естественный смысл, укажи для идиомы краткое пояснение." : action.prompt
        let candidates = Rotation.order(provider, enabled: defaults.bool(forKey: "rotate")).map {
            Inquiry(provider: $0, model: $0.model, passage: passage,
                    question: question.isEmpty ? prompt : question,
                    previous: previous, detailed: defaults.bool(forKey: "detailed"), standalone: standalone)
        }
        defer { if current == requestID && !Task.isCancelled { pending = false } }
        let mode = InferenceMode.selected
        for candidate in candidates where mode != .local {
            if let hit = notebook.entries.first(where: { $0.key == candidate.key }) {
                Vocabulary.shared.collect(hit, book: notebook.book)
                noteID = hit.id
                reply = hit.answer
                return
            }
        }
        do {
            let result = try await AIService().run(candidates, mode: mode, cached: { key in
                notebook.entries.first(where: { $0.key == key })?.answer
            }) { preview in
                guard !Task.isCancelled, self.requestID == current else { return }
                self.reply = preview.isEmpty ? nil : preview
            }
            guard !Task.isCancelled, current == requestID else { return }
            let answer = result.text
            if let hit = notebook.entries.first(where: { $0.key == result.key }) {
                Vocabulary.shared.collect(hit, book: notebook.book)
                noteID = hit.id
                reply = hit.answer
                return
            }
            let item = Note(key: result.key, text: passage.text,
                            question: question.isEmpty ? action.rawValue : question, answer: answer,
                            provider: result.provider)
            notebook.update(item)
            Vocabulary.shared.collect(item, book: notebook.book)
            noteID = item.id
            reply = answer
        } catch {
            if !Task.isCancelled && current == requestID {
                reply = nil
                self.error = error.localizedDescription
            }
        }
    }
}

struct AISettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage("lookupMode") private var lookupMode = ReadingAction.explain
    @AppStorage("translationLanguage") private var language = "Русский"
    @AppStorage("provider") private var chosen = Provider.router
    @AppStorage("rotate") private var rotate = false
    @State private var mode = InferenceMode.selected
    @State private var allowFallback = false
    @AppStorage("detailed") private var detailed = false
    @AppStorage("circle") private var circle = InkColor.seal
    @AppStorage("inkAnimation") private var inkAnimation = true
    @State private var showingPreview = false
    @State private var provider = Provider.router
    @State private var model = ""
    @State private var token = ""
    @State private var hasKey = false
    @State private var available = Set<Provider>()
    @State private var longAnswer = false
    @State private var error: String?
    var onSave: () -> Void = {}

    var body: some View {
        NavigationStack {
            Form {
                InferenceSettings(mode: $mode)
                    .onChange(of: mode) { _, value in
                        error = nil
                        if value != .local && value != .disabled && model.isEmpty { load() }
                    }
                if mode != .disabled { options }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .scrollContentBackground(.hidden)
            .background(PaperStock(paper: paper).ignoresSafeArea())
            .toolbarBackground(paper.color, for: .navigationBar)
            .navigationTitle("Настройки ИИ")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showingPreview) { InkPreview() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() } }
            }
            .onAppear {
                mode = InferenceMode.selected
                #if SWIFT_PACKAGE
                if mode != .disabled { mode = .cloud }
                #endif
                provider = chosen
                allowFallback = rotate
                longAnswer = detailed
                load()
            }
        }.printed(on: paper, shade: shade)
    }

    @ViewBuilder private var options: some View {
        Section {
            Picker("При обводке",selection:$lookupMode) {
                Text("Значение").tag(ReadingAction.meaning)
                Text("Перевод").tag(ReadingAction.translate)
                Text("По контексту").tag(ReadingAction.explain)
            }.pickerStyle(.segmented)
            Picker("Язык перевода",selection:$language) {
                ForEach(["Русский","Английский","Немецкий","Французский","Испанский","Итальянский","Китайский","Турецкий"],id:\.self) { Text($0) }
            }
        } header: { Text("Слова и фразы") } footer: {
            Text("Для словаря и перевода используется только выделение. Для контекста и уточняющих вопросов добавляется предшествующий текст книги.")
        }
        if mode != .local { serviceSection }
        Section {
            Toggle("Подробные ответы", isOn: $longAnswer)
            DyePicker(title: "Обводка для ИИ", selected: $circle)
            Toggle(InkMode.active ? "Печатать ответ по буквам" : "Проявление чернил", isOn: $inkAnimation)
            if inkAnimation && voiceOver {
                Label("При включённом VoiceOver ответ показывается сразу обычным текстом.",
                      systemImage: "speaker.wave.2")
                    .font(.subheadline)
            } else if inkAnimation && reduceMotion {
                Label("На iPad включено «Уменьшение движения». Рукописный ответ появится сразу. Настройку можно изменить в разделе «Универсальный доступ» → «Движение».",
                      systemImage: "info.circle")
                    .font(.subheadline)
            }
            Button("Посмотреть образец") { showingPreview = true }
        } header: {
            Text("Вид ответа")
        } footer: {
            Text("Образец записан заранее и работает без интернета. Настройка анимации применяется сразу.")
        }.listRowBackground(paper.print.opacity(0.048))
        if mode != .local { cloudAccess }
    }

    private var serviceSection: some View {
        Section {
            Picker("Сервис", selection: $provider) {
                ForEach(Provider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .onChange(of: provider) { _, _ in load() }
            TextField("Идентификатор модели", text: $model)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("По умолчанию · " + provider.defaultModel) { model = provider.defaultModel }
        } footer: {
            Text(provider == .router
                 ? "Поддерживаются openrouter/free и модели с окончанием :free. Маршрутизатор выбирает бесплатного исполнителя."
                 : "Квоты зависят от региона и аккаунта. Используйте проект без платного тарифа и проверьте лимиты модели.")
        }.listRowBackground(paper.print.opacity(0.048))
    }

    @ViewBuilder private var cloudAccess: some View {
        Section {
            SecureField(hasKey ? "Ключ сохранён · введите для замены" : "Вставьте API-ключ", text: $token)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Link("Получить ключ в " + provider.rawValue, destination: provider.keyPage)
            if hasKey {
                Button("Удалить ключ с iPad", role: .destructive) {
                    do { try Vault.clear(provider); load() }
                    catch { self.error = error.localizedDescription }
                }
            }
        } header: {
            Text("Доступ")
        } footer: {
            Text("Ключ хранится в Связке ключей этого iPad. Не добавляйте его в исходный код.")
        }.listRowBackground(paper.print.opacity(0.048))
        Section {
            Toggle("Переключаться при лимите", isOn: $allowFallback)
            if allowFallback {
                let enabled = Rotation.order(provider, enabled: true).filter { $0 == provider || available.contains($0) }
                Text(enabled.map(\.rawValue).joined(separator: " → ")).font(.subheadline.bold())
                if enabled.count == 1 {
                    Text("Для резерва добавьте ключ ещё одного сервиса.").font(.footnote)
                }
                ForEach(Provider.allCases, id: \.self) { service in
                    HStack {
                        Image(systemName: available.contains(service) ? "checkmark.circle.fill" : "circle")
                        Text(service.rawValue)
                        Spacer()
                        Text(available.contains(service) ? "Ключ сохранён" : "Без ключа").foregroundStyle(.secondary)
                    }.font(.subheadline)
                }
            }
        } header: {
            Text("Резервные сервисы")
        } footer: {
            Text("После ошибки лимита тот же запрос получит следующий сервис с сохранённым ключом. Чтобы подключить несколько, сохраните ключ каждого по очереди. Основной сервис сохраните последним.")
        }.listRowBackground(paper.print.opacity(0.048))
        Section("Что получит сервис") {
            Text("После сохранения ключа жест в режиме «ИИ» автоматически отправляет выделение и до 750 знаков перед ним. При уточнении отправляется также вопрос и часть предыдущего ответа.")
            Text("История ответов остаётся на iPad. Провайдер может хранить запросы по своим правилам. Ответы могут содержать ошибки и спойлеры.")
        }
    }

    private func load() {
        token = ""
        model = provider.model
        error = nil
        hasKey = false
        guard mode != .local && mode != .disabled else { model = ""; return }
        available = Set(Provider.allCases.filter { (try? Vault.read($0)) != nil })
        do { hasKey = try Vault.read(provider) != nil }
        catch { self.error = error.localizedDescription }
    }

    private func save() {
        if mode == .local || mode == .disabled { finish(); return }
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard provider.valid(name) else { error = CloudError.unknownModel.localizedDescription; return }
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (mode == .automatic || hasKey || !secret.isEmpty), !secret.contains(where: { $0.isWhitespace }) else {
            error = CloudError.key.localizedDescription
            return
        }
        do {
            if !secret.isEmpty { try Vault.save(secret, for: provider) }
            token = ""
            UserDefaults.standard.set(name, forKey: provider.modelKey)
            chosen = provider
            rotate = allowFallback
            finish()
        } catch { self.error = error.localizedDescription }
    }

    private func finish() {
        if mode == .disabled || mode == .cloud { ModelLifetime.shared.invalidate() }
        UserDefaults.standard.set(mode.rawValue, forKey: "inferenceMode")
        detailed = longAnswer
        dismiss()
        onSave()
    }
}

private struct InkPreview: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @AppStorage("shade") private var shade = 0.0
    @State private var replay = UUID()

    var body: some View {
        NavigationStack {
            ScrollView {
                let sample = "Астролябия — старинный прибор. С его помощью по высоте звёзд над горизонтом определяли время и широту места."
                if InkMode.active {
                    TypewriterTab(text: sample, animated: true).id(replay).padding(.top, 24)
                } else {
                    InkAnswer(prompt: "Что значит «астролябия»?", answer: sample)
                        .id(replay).padding(24).frame(maxWidth: 530)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { replay = UUID() } label: {
                    Label("Показать ещё раз", systemImage: "arrow.counterclockwise")
                }.buttonStyle(.bordered).padding()
            }
            .background(PaperStock(paper: paper).ignoresSafeArea())
            .toolbarBackground(paper.color, for: .navigationBar)
            .navigationTitle("Образец ответа")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Готово") { dismiss() } }
        }
        .printed(on: paper, shade: shade)
        .presentationDetents([.medium, .large])
    }
}
