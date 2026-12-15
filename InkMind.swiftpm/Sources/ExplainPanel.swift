import SwiftUI

struct ExplainPanel: View {
    let passage: Passage
    @ObservedObject var notebook: Notebook
    let close: () -> Void
    @AppStorage("provider") private var provider = Provider.router
    @AppStorage("rotate") private var rotate = false
    @State private var active = ""
    @AppStorage("detailed") private var detailed = false
    @State private var draft = ""
    @State private var error: String?
    @State private var pending = true
    @State private var fromCache = false
    @State private var noteID: UUID?
    @State private var settings = false
    @State private var taskID = UUID()
    @State private var sentAt = Date()
    @State private var previous = ""
    @State private var question = ""
    @State private var action: ReadingAction?

    private var note: Note? { notebook.entries.first { $0.id == noteID } }
    private var inkPrompt: String {
        if !question.isEmpty { return String(question.prefix(100)) }
        let selected = action ?? passage.action
        if selected == .explain && passage.text.count <= 45 {
            return "Что значит «\(passage.text)»?"
        }
        return selected.prompt
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(Color.jade)
                Text(passage.text)
                    .font(.system(.title3, design: .serif, weight: .semibold)).lineLimit(2)
                Spacer()
                if let item = note {
                    Button {
                        var edited = item
                        edited.saved.toggle()
                        notebook.update(edited)
                    } label: { Image(systemName: item.saved ? "bookmark.fill" : "bookmark") }
                    .accessibilityLabel(item.saved ? "Из словаря" : "В словарь")
                }
                Button { settings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Настроить ИИ")
                Button(action: close) { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary) }
                    .accessibilityLabel("Закрыть")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ReadingAction.allCases, id: \.self) { option in
                        Button(option.rawValue) {
                            question = ""
                            previous = ""
                            action = option
                            taskID = UUID()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint((action ?? passage.action) == option && question.isEmpty ? Color.jade : Color.secondary)
                    }
                }
            }
            if let error {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(error)
                        HStack {
                            Button("Настроить ИИ") { settings = true }.buttonStyle(.borderedProminent)
                            Button("Повторить") { taskID = UUID() }.buttonStyle(.bordered)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        InkAnswer(prompt: inkPrompt, sentAt: sentAt, answer: note?.answer)
                        if pending {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("Запрос · " + active).font(.caption).foregroundStyle(.secondary)
                            }
                        } else if let item = note {
                            Text((fromCache ? "Из истории · " : "") + (item.provider ?? provider.rawValue))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.id(sentAt)
            }
            HStack {
                TextField("Задать вопрос об этом фрагменте", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.send).onSubmit(askMore)
                Button(action: askMore) {
                    Image(systemName: "arrow.up.circle.fill").font(.title)
                }
                .disabled(pending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Спросить")
            }
        }
        .padding(20)
        .background(Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(white: 0.14, alpha: 1)
                : UIColor(red: 0.995, green: 0.978, blue: 0.93, alpha: 1)
        }), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.secondary.opacity(0.18)))
        .shadow(color: .black.opacity(0.16), radius: 24, y: 8)
        .task(id: taskID) { await fetch() }
        .sheet(isPresented: $settings) {
            AISettings { taskID = UUID() }
        }
    }

    private func askMore() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pending, !value.isEmpty else { return }
        question = String(value.prefix(600))
        previous = note?.answer ?? ""
        draft = ""
        taskID = UUID()
    }

    @MainActor private func fetch() async {
        sentAt = Date()
        let requestID = taskID
        let selected = action ?? passage.action
        let candidates = Rotation.order(provider, enabled: rotate).map {
            Inquiry(provider: $0, model: $0.model, passage: passage,
                    question: question.isEmpty ? selected.prompt : question,
                    previous: previous, detailed: detailed)
        }
        pending = true
        error = nil
        noteID = nil
        defer { if taskID == requestID && !Task.isCancelled { pending = false } }
        for candidate in candidates {
            let hash = candidate.key
            if let hit = notebook.entries.first(where: { $0.key == hash }) {
                fromCache = true
                noteID = hit.id
                return
            }
        }
        fromCache = false
        do {
            let (inquiry, answer) = try await Rotation.run(candidates, key: Vault.read) { request, token in
                active = request.provider.rawValue
                return try await request.ask(token: token)
            }
            guard !Task.isCancelled, taskID == requestID else { return }
            let item = Note(key: inquiry.key, text: passage.text,
                            question: question.isEmpty ? selected.rawValue : question, answer: answer,
                            provider: inquiry.provider.rawValue)
            notebook.update(item)
            noteID = item.id
            if note == nil { error = notebook.error ?? "Не удалось сохранить ответ." }
        } catch {
            if !Task.isCancelled && taskID == requestID { self.error = error.localizedDescription }
        }
    }
}

struct AISettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("provider") private var chosen = Provider.router
    @AppStorage("rotate") private var rotate = false
    @State private var allowFallback = false
    @AppStorage("detailed") private var detailed = false
    @AppStorage("inkAnimation") private var inkAnimation = true
    @State private var previewID: Date?
    @State private var provider = Provider.router
    @State private var model = ""
    @State private var token = ""
    @State private var hasKey = false
    @State private var longAnswer = false
    @State private var error: String?
    var onSave: () -> Void = {}

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Сервис", selection: $provider) {
                        ForEach(Provider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .onChange(of: provider) { _, _ in load() }
                    TextField("Идентификатор модели", text: $model)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("По умолчанию · " + provider.defaultModel) { model = provider.defaultModel }
                    Toggle("Подробные ответы", isOn: $longAnswer)
                } footer: {
                    Text(provider == .router
                         ? "Поддерживаются openrouter/free и модели с окончанием :free. Маршрутизатор выбирает бесплатного исполнителя."
                         : "Квоты зависят от региона и аккаунта. Используйте проект без платного тарифа и проверьте лимиты модели.")
                }
                Section {
                    Toggle("Проявление чернил", isOn: $inkAnimation)
                    Button("Посмотреть образец") { previewID = Date() }
                    if let previewID {
                        InkAnswer(prompt: "Что значит «астролябия»?", sentAt: previewID,
                                  answer: "Астролябия — старинный прибор. С его помощью по высоте звёзд над горизонтом определяли время и широту места.")
                            .id(previewID)
                    }
                } header: {
                    Text("Вид ответа")
                } footer: {
                    Text("Образец записан заранее и работает без интернета. Настройка анимации применяется сразу.")
                }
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
                }
                Section {
                    Toggle("Переключаться при лимите", isOn: $allowFallback)
                    if allowFallback {
                        Text(Rotation.order(provider, enabled: true).map(\.rawValue).joined(separator: " → "))
                            .font(.subheadline)
                    }
                } header: {
                    Text("Резервные сервисы")
                } footer: {
                    Text("После ошибки лимита тот же запрос получит следующий сервис с сохранённым ключом. Чтобы подключить несколько, сохраните ключ каждого по очереди. Основной сервис сохраните последним.")
                }
                Section("Что получит сервис") {
                    Text("После сохранения ключа жест в режиме «ИИ» автоматически отправляет выделение и до 750 знаков перед ним. При уточнении отправляется также вопрос и часть предыдущего ответа.")
                    Text("История ответов остаётся на iPad. Провайдер может хранить запросы по своим правилам. Ответы могут содержать ошибки и спойлеры.")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Настройки ИИ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() } }
            }
            .onAppear {
                provider = chosen
                allowFallback = rotate
                longAnswer = detailed
                load()
            }
        }
    }

    private func load() {
        token = ""
        model = provider.model
        error = nil
        hasKey = false
        do { hasKey = try Vault.read(provider) != nil }
        catch { self.error = error.localizedDescription }
    }

    private func save() {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard provider.valid(name) else { error = CloudError.unknownModel.localizedDescription; return }
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (hasKey || !secret.isEmpty), !secret.contains(where: { $0.isWhitespace }) else {
            error = CloudError.key.localizedDescription
            return
        }
        do {
            if !secret.isEmpty { try Vault.save(secret, for: provider) }
            token = ""
            UserDefaults.standard.set(name, forKey: provider.modelKey)
            chosen = provider
            rotate = allowFallback
            detailed = longAnswer
            dismiss()
            onSave()
        } catch { self.error = error.localizedDescription }
    }
}
