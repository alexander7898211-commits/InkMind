import SwiftUI
import Vision
import PencilKit

enum WrittenText {
    static func read(_ image:UIImage) async -> String {
        guard let cg = image.cgImage else { return "" }
        return await Task.detached(priority:.userInitiated) { () -> String in
            do {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                let languages = try request.supportedRecognitionLanguages()
                let preferred = languages.filter { $0.hasPrefix("ru") } + languages.filter { $0 == "en-US" }
                if !preferred.isEmpty { request.recognitionLanguages = preferred }
                try VNImageRequestHandler(cgImage:cg,options:[:]).perform([request])
                return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:"\n")
            } catch { return "" }
        }.value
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
    var body: some View {
        VStack(spacing:14) {
            HStack {
                Button("Отмена") { dismiss() }
                Spacer()
                Text("Рукопись").font(.system(.headline,design:.serif))
                Spacer()
                Button("Вставить") { insert(text); dismiss() }.bold().disabled(busy || text.isEmpty)
            }
            if let image { Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:200) }
            else { PaperPad(doc:doc).frame(minHeight:142) }
            HStack {
                Button("Распознать на iPad") { recognize() }.buttonStyle(.bordered).disabled(busy || (image == nil && doc.empty))
                if busy { ProgressView() }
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
            let result = await WrittenText.read(sheet)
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
