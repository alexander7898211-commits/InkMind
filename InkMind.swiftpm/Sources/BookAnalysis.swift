import SwiftUI

struct BookAnalysis: View {
    let source: ReadingMaterial
    var keep: ((String)->Void)? = nil
    var initialJob = "Выжимка"
    @State private var job = "Выжимка"
    @State private var send = false
    @State private var question = ""
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @State private var useQuotes = false
    @State private var detailed = false
    @State private var work: Task<Void,Never>?
    @State private var request = UUID()
    @State private var localJob = false
    @AppStorage("inferenceMode") private var mode = InferenceMode.automatic
    @State private var status = ""
    @State private var answer = ""
    @State private var problem: String?
    @State private var settings = false
    private var input: String { useQuotes ? source.quotes : source.text }
    private var pieces: [String] { ReadingMaterial.chunks(input) }
    private var count: Int { pieces.count + (pieces.count > 1 ? 1 : 0) }
    private var instruction: String {
        switch job {
        case "План действий": return "Составь чек-лист задач из записи. Сохрани явно указанные сроки и ответственных, пропуски не домысливай."
        case "Подготовка встречи": return "Подготовь повестку, перечисли открытые вопросы и решения, которые нужно принять. Используй только сведения из записи."
        case "Протокол": return "Выдели решения, разногласия, следующие шаги и сроки по итогам встречи. Не выдумывай фактов."
        case "Идеи": return "Предложи три направления развития идеи из записи, объясни каждое и дай вопрос для проверки. Отделяй предположения от фактов."
        case "Редактор": return "Исправь ошибки, сгруппируй по темам и верни аккуратно оформленный текст. Не меняй смысл."
        case "Спросить": return "Ответь по материалу на вопрос читателя. Если сведений нет, скажи об этом. Вопрос: "+String(question.prefix(600))
        default: break
        }
        if source.comparison {
            return "Сравни две записи. Назови общую идею и объясни, в чём сходятся и расходятся авторы. Подтверди вывод короткими словами каждого. Если связь поверхностная, объясни почему. Не придумывай сюжеты и биографии."
        }
        let kind = useQuotes ? "отмеченных читателем цитат" : (source.excerpt ? "начала главы" : "текста")
        return detailed ?
            "Сделай анализ \(kind). Раскрой основную мысль, мотивы или аргументы и одно важное противоречие. Подкрепи выводы деталями из материала." :
            "Сделай краткую выжимку из \(kind) в трёх предложениях. Сохрани ключевые факты и мысль автора."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    Text(source.title).font(.system(.title2,design:.serif,weight:.semibold))
                    if !source.comparison {
                        if !source.quotes.isEmpty {
                            Picker("Материал",selection:$useQuotes) {
                                Text("Текст").tag(false)
                                Text("Мои цитаты").tag(true)
                            }.pickerStyle(.segmented).disabled(work != nil)
                        }
                        Picker("Задача",selection:$job) {
                            ForEach(["Выжимка","Анализ","План действий","Подготовка встречи","Протокол","Идеи","Редактор","Спросить"],id:\.self) { Text($0) }
                        }.pickerStyle(.menu).disabled(work != nil)
                        if job=="Спросить" {TextField("Вопрос",text:$question,axis:.vertical).textFieldStyle(.roundedBorder).disabled(work != nil)}
                    }
                    if mode == .disabled {
                        Text("ИИ отключён")
                        Button("Настройки ИИ") { settings = true }
                    } else if input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        Text("Нет доступного текста для разбора. Сканам PDF нужен текстовый слой.")
                    } else {
                        if source.excerpt && !useQuotes { Text("Доступно начало главы до 48 000 знаков.").bold() }
                        if source.comparison { Text(input).lineSpacing(5) }
                        else {
                            DisclosureGroup("Показать текст для разбора") {
                                Text(input).font(.system(.body,design:.serif)).lineSpacing(4).textSelection(.enabled).padding(.top,12)
                            }
                        }
                        Text(mode == .local ? "Разбор выполняется на iPad без отправки текста. Большие главы могут обрабатываться долго." :
                            "Выбранный текст получит настроенный сервис ИИ. При включённом резерве возможна передача другому сервису. Облачных запросов до переключений — \(count)." + (mode == .automatic ? " Если облако недоступно, разбор продолжится на iPad при наличии модели." : ""))
                            .font(.footnote).foregroundStyle(.secondary)
                        if count > 1 {
                            Text("Большой текст разбирается по частям. Последний запрос объединит краткие выводы.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if work == nil {
                            Button(source.comparison ? "Сравнить с помощью ИИ" : "Начать разбор") { begin() }
                                .buttonStyle(.borderedProminent)
                        } else {
                            HStack {
                                ProgressView()
                                Text(status)
                                Spacer()
                                Button("Остановить") { stop() }
                            }
                        }
                    }
                    if let problem {
                        Text(problem)
                        Button("Настройки ИИ") { settings = true }
                    }
                    if !answer.isEmpty {
                        Hairline()
                        if InkMode.active {
                            TypewriterTab(text: answer, animated: UserDefaults.standard.object(forKey: "inkAnimation") as? Bool != false)
                        } else {
                            Text(answer).font(.system(.title3,design:.serif)).lineSpacing(6).textSelection(.enabled)
                        }
                        if let keep {Button("Вставить результат"){keep(answer)}}
                        else {Button("Сохранить в блокноты"){if PadStore.shared.save(PadFile(title:source.title,pages:[PadPage(text:answer)])){dismiss()}}}
                        Button("Slack или Miro"){send=true}
                        ShareLink(item:answer) { Label("Поделиться выводом",systemImage:"square.and.arrow.up") }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(24)
            }.background(PaperStock(paper:paper).ignoresSafeArea())
                .navigationTitle(source.comparison ? "Параллели" : "Разбор с ИИ")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Готово") { stop(); dismiss() } }
        }.printed(on:paper)
            .onAppear{if job=="Выжимка"{job=initialJob}}
            .onChange(of:useQuotes) { _,_ in answer = ""; problem = nil }
            .sheet(isPresented:$send){TeamSend(text:answer)}
            .onChange(of:job) { _,v in detailed=v=="Анализ"; answer = ""; problem = nil }
            .onChange(of: mode) { _, _ in stop(); problem = nil }
            .onDisappear { stop() }
            .sheet(isPresented:$settings) { AISettings() }
    }

    private func stop() { work?.cancel(); request = UUID(); work = nil }
    private func begin() {
        let chunks = pieces, id = UUID(), prompt = instruction
        request = id
        localJob = mode == .local
        problem = nil
        answer = ""
        work = Task { @MainActor in
            defer { if request == id { work = nil } }
            do {
                var notes = [String]()
                if chunks.count > 1 {
                    for (n,part) in chunks.enumerated() {
                        try Task.checkCancellation()
                        status = "Часть \(n+1) из \(chunks.count)"
                        let text = try await ask(part,"Сожми этот фрагмент до 4 предложений. Сохрани ключевые детали, события и аргументы для следующей задачи. " + prompt,id:id,preview:false)
                        notes.append(String(text.prefix(650)))
                    }
                }
                try Task.checkCancellation()
                status = "Готовлю вывод"
                let input = notes.isEmpty ? chunks[0] : notes.joined(separator:"\n")
                let task = notes.isEmpty ? prompt : "Ниже конспекты частей в исходном порядке. Не выдавай пересказ за дословные цитаты. " + prompt
                let result = try await ask(input,task,id:id,preview:true)
                if request == id { answer = result }
            } catch {
                if request == id && !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    private func ask(_ input: String, _ prompt: String, id: UUID, preview: Bool) async throws -> String {
        let defaults = UserDefaults.standard
        let first = Provider(rawValue:defaults.string(forKey:"provider") ?? "") ?? .router
        let passage = Passage(range:NSRange(location:0,length:input.utf16.count),text:input,context:"",action:.summarize)
        let candidates = Rotation.order(first,enabled:defaults.bool(forKey:"rotate")).map {
            Inquiry(provider:$0,model:$0.model,passage:passage,question:prompt,previous:"",detailed:true)
        }
        let result = try await AIService().run(candidates, mode: localJob ? .local : mode, onLocal: {
            if request == id {
                localJob = true
                status += " · на iPad"
            }
        }) { part in
            if preview && request == id && !Task.isCancelled { answer = part }
        }
        return result.text
    }
}
