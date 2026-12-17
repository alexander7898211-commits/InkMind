import SwiftUI
import Vision
import PencilKit
import NaturalLanguage

struct WritingLanguage: View {
    @AppStorage("writingLanguage") var language = "ru"
    var body: some View {
        Picker("Язык рукописи",selection:$language) {
            Text("Русский").tag("ru")
            Text("Английский").tag("en")
            Text("Авто").tag("auto")
        }.pickerStyle(.segmented)
    }
}

enum WrittenText {
    static func read(_ image:UIImage) async -> String {
        await options(image).first ?? ""
    }

    static func options(_ image:UIImage) async -> [String] {
        guard let cg = image.cgImage else { return [] }
        let mode = UserDefaults.standard.string(forKey:"writingLanguage") ?? "ru"
        return await Task.detached(priority:.userInitiated) { () -> [String] in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let supported = (try? request.supportedRecognitionLanguages()) ?? []
            let ordered = ["ru","en"].compactMap { code in supported.first { $0.hasPrefix(code) } }
            let allowed = mode == "auto" ? ordered : ordered.filter { $0.hasPrefix(mode) }
            if !allowed.isEmpty { request.recognitionLanguages = allowed }
            request.automaticallyDetectsLanguage = mode == "auto"
            if mode == "ru" { request.customWords = ["почему","объясни","персонаж","глава","цитата","заметка","означает","читатель","рассказчик"] }
            do { try VNImageRequestHandler(cgImage:cg,options:[:]).perform([request]) }
            catch { return [] }
            var boxes=[CGRect]()
            var rows=[[VNRecognizedText]]()
            for item in request.results ?? [] {
                let candidates=item.topCandidates(5)
                guard !candidates.isEmpty else{continue}
                boxes.append(VNImageRectForNormalizedRect(item.boundingBox,cg.width,cg.height))
                rows.append(candidates)
            }
            guard !rows.isEmpty else { return [] }
            let raw = WritingAlphabet.join(rows.map { $0[0].string },boxes:boxes)
            let lang = mode == "auto" ? NLLanguageRecognizer.dominantLanguage(for:raw)?.rawValue : mode
            let sorted = rows.map { row in
                row.map { item -> (String,Double) in
                    let value = WritingAlphabet.repair(item.string,language:lang)
                    let letters = value.unicodeScalars.filter { CharacterSet.letters.contains($0) }
                    let matched = letters.filter { lang == "ru" ? (0x400...0x4FF).contains($0.value) : $0.value < 128 }
                    let ratio = Double(matched.count)/Double(max(1,letters.count))
                    let score = Double(item.confidence) + (lang == "ru" || lang == "en" ? 0.32*ratio : 0)
                    return (value,score)
                }.sorted { $0.1 > $1.1 }
            }
            var output = [WritingAlphabet.repair(WritingAlphabet.join(sorted.map { $0[0].0 },boxes:boxes),language:lang)]
            if raw != output[0] { output.append(raw) }
            for index in sorted.indices where sorted[index].count > 1 {
                var lines = sorted.map { $0[0].0 }
                lines[index] = sorted[index][1].0
                let value = WritingAlphabet.repair(WritingAlphabet.join(lines,boxes:boxes),language:lang)
                if !output.contains(value) { output.append(value) }
                if output.count >= 4 { break }
            }
            return output
        }.value
    }
}

struct WritingChoices: View {
    var options:[String]
    @Binding var text:String
    var body: some View {
        if options.count > 1 {
            Menu("Другие варианты") {
                ForEach(options,id:\.self) { value in Button(String(value.prefix(100))) { text = value } }
            }
        }
    }
}

struct WriteText: View {
    @StateObject private var doc=DrawingDocument()
    @ObservedObject private var models=PenModels.shared
    var image:UIImage?
    var page:PadPage?
    var notebookMode:String?=nil
    var context=PenContext()
    var question:String?
    var insert:(String)->Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper=Paper.paper
    @AppStorage("useDigitalInk") private var digital=true
    @AppStorage("inkInterrupted") private var interrupted=false
    @AppStorage("writingLanguage") private var language="ru"
    @AppStorage("useInkContext") private var contextual=true
    @AppStorage("usePenWords") private var corrections=true
    @State private var text=""
    @State private var status=""
    @State private var busy=false
    @State private var variants=[String]()
    @State private var correction:PenCorrection?
    @State private var job:Task<Void,Never>?
    private var hints:PenContext {contextual ? context:PenContext(useLines:false)}
    private var code:String {
        if language != "auto" {return language}
        let first=hints.suggestedLanguage
        return models.ready.contains(first) ? first:models.ready.sorted().first ?? first
    }
    private var canReadInk:Bool {
        image==nil || page?.layers.contains(where:{$0.visible && !$0.ink.isEmpty})==true
    }
    private var wantsInk:Bool {PenModels.supported && digital && canReadInk}
    private var needsModel:Bool {wantsInk && !models.ready.contains(code)}
    private var buttonTitle:String {
        if needsModel {return "Распознать через Apple"}
        return wantsInk ? "Распознать почерк":"Распознать на iPad"
    }
    private var confirmTitle:String {
        if question != nil {return "Спросить"}
        if notebookMode=="typeInk" {return "Создать лист"}
        if notebookMode=="ocr" {return "Сохранить для поиска"}
        return "Вставить"
    }
    private var heading:some View {
        HStack{
            Button("Отмена"){dismiss()}
            Spacer()
            Text(question==nil ? "Рукопись":"Вопрос к книге").font(.system(.headline,design:.serif))
            Spacer()
            Button(confirmTitle){
                insert(text);dismiss()
            }.bold().disabled(busy || text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }
    }
    private var engineBar:some View {
        HStack(spacing:12){
            if canReadInk && PenModels.supported {
                Menu{
                    Picker("Распознавание",selection:$digital){
                        Text("Google Digital Ink").tag(true)
                        Text("Apple").tag(false)
                    }
                    Toggle("Учитывать контекст",isOn:$contextual)
                    Toggle("Мои исправления",isOn:$corrections)
                }label:{Label(digital ? "Digital Ink":"Apple",systemImage:"slider.horizontal.3")}
            }
            Spacer()
            if needsModel {
                if models.pending != nil {
                    ProgressView().controlSize(.small)
                    Text("Загрузка модели…")
                }else{
                    Button("Загрузить \(PenModels.name(code).lowercased()) по Wi-Fi"){
                        models.download(code)
                    }.buttonStyle(.borderedProminent).tint(paper.print).foregroundStyle(paper.color)
                }
            }else if wantsInk{
                Label(PenModels.name(code)+" · на iPad",systemImage:"checkmark.circle")
            }
        }.font(.subheadline)
    }
    var body:some View {
        VStack(spacing:10){
            heading
            if let question {Text("«\(question)»").lineLimit(2).font(.system(.title3,design:.serif))}
            if notebookMode=="typeInk" {
                Text("Проверьте текст. Печатная копия появится на следующем листе, рукопись сохранится.").font(.footnote)
            } else if notebookMode=="write" {
                Text("Напишите текст в поле, распознайте и проверьте его перед вставкой на этот лист.").font(.footnote)
            }
            WritingLanguage().disabled(busy)
            engineBar.disabled(busy)
            if interrupted && !digital {
                Text("Распознавание прервалось. Включён Apple. Вернуть Digital Ink можно в меню выше.").font(.footnote)
            }
            if let image {Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:200)}
            else {PaperPad(doc:doc).frame(minHeight:135).disabled(busy)}
            HStack{
                Button(buttonTitle){recognize()}.buttonStyle(.bordered)
                    .disabled(busy || models.reading || models.pending != nil || (image==nil && doc.empty))
                if busy {ProgressView()}
                else {WritingChoices(options:variants,text:$text)}
            }
            if needsModel && !models.message.isEmpty {Text(models.message).font(.footnote)}
            else if needsModel {Text("После загрузки распознавание работает без интернета. Google может получать служебные метрики без текста рукописи.").font(.caption).foregroundStyle(.secondary)}
            if !status.isEmpty {Text(status).font(.footnote).foregroundStyle(.secondary)}
            TextEditor(text:$text).scrollContentBackground(.hidden).frame(minHeight:78,maxHeight:question==nil ? 168:108)
                .padding(8).background(paper.print.opacity(0.055),in:RoundedRectangle(cornerRadius:8))
                .disabled(busy).autocorrectionDisabled().accessibilityLabel("Текст рукописи")
            if let initial=variants.first,text != initial,!text.isEmpty {
                Button{
                    correction=PenCorrection.change(initial,text) ?? PenCorrection(from:"",to:"")
                }label:{Label("Запомнить исправление",systemImage:"book.closed")}
                .font(.subheadline)
            }
            if question != nil {
                Text(InferenceMode.selected == .local ? "Вопрос и отрывок обрабатываются на iPad. Рисунок останется на устройстве." : "Проверьте вопрос. При обращении к облаку сервис получит вопрос, отрывок, предшествующий текст и часть прошлого ответа. Рисунок останется на iPad.").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(20).printed(on:paper)
            .sheet(item:$correction){PenCorrectionEditor(entry:$0)}
            .onAppear{models.refresh();if image != nil && variants.isEmpty && !busy {recognize()}}
            .onChange(of:digital){_,_ in interrupted=false}
            .onDisappear{job?.cancel()}
    }

    private func recognize(){
        guard !busy,!models.reading else{return}
        let drawing:PKDrawing
        if let page {
            let layers=page.layers.filter(\.visible).compactMap{try? PKDrawing(data:$0.ink)}
            drawing=PKDrawing(strokes:layers.flatMap(\.strokes))
        }else{drawing=doc.canvas.drawing}
        let useInk=wantsInk && !needsModel && !drawing.strokes.isEmpty
        let locale=code,ctx=hints
        let dictionary=PenDictionary(corrections ? PenWords.shared.list:[])
        busy=true;status=""
        job=Task{@MainActor in
            defer{busy=false}
            var found=[String]()
            if useInk {found=await models.read(drawing,code:locale,context:ctx,dictionary:dictionary)}
            guard !Task.isCancelled else{return}
            if found.isEmpty,let sheet=image ?? SketchRenderer.image(drawing,limit:1700,paper:true) {
                let vision=await WrittenText.options(sheet)
                found=ctx.ranked(vision,dictionary:dictionary)
                status=useInk ? "Digital Ink не разобрал запись. Показан вариант Apple.":"Распознано через Apple."
            }else if !found.isEmpty {
                status="Digital Ink · "+PenModels.name(locale)+(question==nil ? ". Проверьте текст перед вставкой.":".")
            }
            guard !Task.isCancelled else{return}
            variants=question==nil ? found:found.map{String($0.prefix(600))}
            if let best=variants.first {text=best}
            else {status="Не удалось прочитать. Проверьте язык или введите текст вручную."}
        }
    }
}

// Observe the stationary end of a stroke without taking input from PencilKit.
final class HoldObserver: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private var point = CGPoint.zero
    private var since = 0.0
    var callback: ((Bool)->Void)?
    override init(target:Any?,action:Selector?) {
        super.init(target:target,action:action)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
        delaysTouchesBegan = false
        delegate = self
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent) {
        guard let t = touches.first else { return }
        callback?(false)
        point = t.location(in:view); since = t.timestamp
        state = .began
    }
    override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent) {
        guard let t = touches.first else { return }
        let p = t.location(in:view)
        if hypot(p.x-point.x,p.y-point.y)>4 { point=p; since=t.timestamp }
        state = .changed
    }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent) {
        callback?((touches.first?.timestamp ?? 0)-since > 0.38)
        state = .ended
    }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent) { callback?(false); state = .cancelled }
}

extension PKDrawing {
    func refined() -> PKDrawing? {
        guard let stroke = strokes.last,stroke.path.count > 4,
              let points = SnapShape.refine(stroke.path.map { $0.location }) else { return nil }
        let ref = stroke.path[stroke.path.count/2]
        let controls = points.enumerated().map { n,p in
            PKStrokePoint(location:p,timeOffset:Double(n)*0.01,size:ref.size,opacity:ref.opacity,force:ref.force,azimuth:ref.azimuth,altitude:ref.altitude)
        }
        let path = PKStrokePath(controlPoints:controls,creationDate:Date())
        let last = PKStroke(ink:stroke.ink,path:path,transform:stroke.transform,mask:nil)
        return PKDrawing(strokes:Array(strokes.dropLast())+[last])
    }
}
