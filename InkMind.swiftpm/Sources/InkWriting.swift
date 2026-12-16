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
            request.recognitionLanguages = mode == "auto" ? ordered : ordered.filter { $0.hasPrefix(mode) }
            if request.recognitionLanguages.isEmpty { request.recognitionLanguages = ["en-US"] }
            request.automaticallyDetectsLanguage = mode == "auto"
            if mode == "ru" { request.customWords = ["почему","объясни","персонаж","глава","цитата","заметка","означает","читатель","рассказчик"] }
            do { try VNImageRequestHandler(cgImage:cg,options:[:]).perform([request]) }
            catch { return [] }
            let rows = (request.results ?? []).map { $0.topCandidates(5) }.filter { !$0.isEmpty }
            guard !rows.isEmpty else { return [] }
            let raw = rows.map { $0[0].string }.joined(separator:"\n")
            let lang = mode == "auto" ? NLLanguageRecognizer.dominantLanguage(for:raw)?.rawValue : mode
            let sorted = rows.map { row in
                row.map { item -> (String,Double) in
                    let value = repair(item.string,language:lang)
                    let letters = value.unicodeScalars.filter { CharacterSet.letters.contains($0) }
                    let matched = letters.filter { lang == "ru" ? (0x400...0x4FF).contains($0.value) : $0.value < 128 }
                    let ratio = Double(matched.count)/Double(max(1,letters.count))
                    let score = Double(item.confidence) + (lang == "ru" || lang == "en" ? 0.32*ratio : 0)
                    return (value,score)
                }.sorted { $0.1 > $1.1 }
            }
            var output = [sorted.map { $0[0].0 }.joined(separator:"\n")]
            if raw != output[0] { output.append(raw) }
            for index in sorted.indices where sorted[index].count > 1 {
                var lines = sorted.map { $0[0].0 }
                lines[index] = sorted[index][1].0
                let value = lines.joined(separator:"\n")
                if !output.contains(value) { output.append(value) }
                if output.count >= 4 { break }
            }
            return output
        }.value
    }

    // Only harmonise look-alike characters within a mixed-alphabet word.
    static func repair(_ source:String,language:String?) -> String {
        guard language == "ru" || language == "en" else { return source }
        let pairs = zip("ABCEHKMOPTXaceopxy","АВСЕНКМОРТХасеорху")
        let mapping = Dictionary(uniqueKeysWithValues:pairs.map { language == "ru" ? ($0.0,$0.1) : ($0.1,$0.0) })
        var word = "", result = ""
        func flush() {
            if word.unicodeScalars.contains(where:{ (0x400...0x4FF).contains($0.value) }),
               word.unicodeScalars.contains(where:{ $0.value < 128 }) {
                result += String(word.map { mapping[$0] ?? $0 })
            } else { result += word }
            word = ""
        }
        for c in source {
            if c.isLetter { word.append(c) } else { flush(); result.append(c) }
        }
        flush()
        return result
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
    @StateObject private var doc = DrawingDocument()
    @State var text = ""
    var image: UIImage?
    var insert: (String)->Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @State private var busy = false
    @State private var error = ""
    @State private var variants = [String]()
    var body: some View {
        VStack(spacing:14) {
            HStack {
                Button("Отмена") { dismiss() }
                Spacer()
                Text("Рукопись").font(.system(.headline,design:.serif))
                Spacer()
                Button("Вставить") { insert(text); dismiss() }.bold().disabled(busy || text.isEmpty)
            }
            WritingLanguage().disabled(busy)
            if let image { Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:200) }
            else { PaperPad(doc:doc).frame(minHeight:142) }
            HStack {
                Button("Распознать на iPad") { recognize() }.buttonStyle(.bordered).disabled(busy || (image == nil && doc.empty))
                if busy { ProgressView() } else { WritingChoices(options:variants,text:$text) }
            }
            Text(error.isEmpty ? "Проверьте распознанный текст перед вставкой." : error).font(.footnote)
            TextEditor(text:$text).scrollContentBackground(.hidden).frame(minHeight:90,maxHeight:210)
                .padding(8).background(paper.print.opacity(0.055),in:RoundedRectangle(cornerRadius:8))
        }.padding(20).printed(on:paper).onAppear { if image != nil { recognize() } }
    }
    private func recognize() {
        guard let sheet = image ?? SketchRenderer.image(doc.canvas.drawing,limit:2100,paper:true) else { return }
        busy = true
        Task {
            variants = await WrittenText.options(sheet)
            let result = variants.first ?? ""
            if result.isEmpty { error = "Не удалось прочитать. Напишите крупнее печатными буквами или введите вручную." }
            else { text = result; error = "" }
            busy = false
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
