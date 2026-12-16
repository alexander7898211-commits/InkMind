import SwiftUI
import PencilKit
import Vision

enum Brush: String, CaseIterable {
    case ink = "Ручка", pencil = "Карандаш", marker = "Маркер", erase = "Ластик"
    case fountain = "Перо", liner = "Линер", watercolor = "Акварель", crayon = "Мелок", wide = "Широкий маркер"
    case lasso = "Лассо"
    static let basic: [Brush] = [.ink, .pencil, .marker, .erase]
    static let studio: [Brush] = [.ink,.fountain,.liner,.pencil,.crayon,.marker,.wide,.watercolor,.lasso,.erase]
    var symbol: String {
        switch self {
        case .lasso: return "lasso"
        case .ink: return "pencil.tip"
        case .pencil: return "pencil"
        case .marker: return "highlighter"
        case .fountain: return "fountainpen"
        case .liner: return "pencil.line"
        case .wide: return "paintbrush.fill"
        case .watercolor: return "paintbrush.pointed"
        case .crayon: return "pencil.tip.crop.circle"
        case .erase: return "eraser"
        }
    }
}

@MainActor final class DrawingDocument: NSObject, ObservableObject, PKCanvasViewDelegate {
    let canvas = PKCanvasView()
    private var undoStack = [PKDrawing]()
    private var redoStack = [PKDrawing]()
    @Published private(set) var version = 0
    private var current = PKDrawing()
    private var prior: PKDrawing?
    var empty: Bool { current.strokes.isEmpty }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private var canRefine = true
    private var initialCount = 0
    private var strokeID = UUID()

    init(initial: Data? = nil) {
        super.init()
        if let initial, let drawing = try? PKDrawing(data: initial) { current = drawing }
        canvas.overrideUserInterfaceStyle = .light
        canvas.drawing = current
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.drawingPolicy = .anyInput
        canvas.delegate = self
        let observer = HoldObserver(target:nil,action:nil)
        observer.callback = { [weak self] held in
            guard let self else { return }
            if !held { self.strokeID = UUID(); self.initialCount = self.canvas.drawing.strokes.count; return }
            let key = self.strokeID
            Task { @MainActor [weak self] in
                try? await Task.sleep(for:.milliseconds(100))
                guard let self, self.strokeID == key, self.canRefine,
                    UserDefaults.standard.object(forKey:"snapShapes") as? Bool != false,
                    self.current.strokes.count == self.initialCount + 1,
                    let corrected = self.current.refined() else { return }
                self.show(corrected)
            }
        }
        canvas.addGestureRecognizer(observer)
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        prior = current
    }
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        let next = canvasView.drawing
        guard prior != nil || next.dataRepresentation() != current.dataRepresentation() else { return }
        undoStack.append(prior ?? current)
        if undoStack.count > 60 { undoStack.removeFirst() }
        prior = nil
        current = next
        redoStack.removeAll()
        version += 1
    }
    private func show(_ drawing: PKDrawing) {
        prior = nil
        current = drawing
        canvas.drawing = drawing
        version += 1
    }
    func load(_ data:Data) {
        strokeID = UUID()
        undoStack.removeAll(); redoStack.removeAll()
        show((try? PKDrawing(data:data)) ?? PKDrawing())
    }
    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(current)
        show(last)
    }
    func redo() {
        guard let last = redoStack.popLast() else { return }
        undoStack.append(current)
        show(last)
    }
    func clear() {
        if !empty { undoStack.append(current); redoStack.removeAll(); show(PKDrawing()) }
    }
    func configure(_ brush: Brush, _ color: UIColor, _ width: CGFloat) {
        canRefine = brush != .erase && brush != .lasso
        let type: PKInkingTool.InkType
        let factor: CGFloat
        switch brush {
        case .ink: type = .pen; factor = 1
        case .pencil: type = .pencil; factor = 1.5
        case .marker: type = .marker; factor = 3
        case .wide: type = .marker; factor = 7
        case .liner: type = .monoline; factor = 1
        case .fountain: type = .fountainPen; factor = 1.2
        case .watercolor: type = .watercolor; factor = 5
        case .crayon: type = .crayon; factor = 2
        case .lasso: canvas.tool = PKLassoTool(); return
        case .erase: canvas.tool = PKEraserTool(.vector); return
        }
        let range = type.validWidthRange
        canvas.tool = PKInkingTool(type, color: InkMode.active ? UIColor.black.withAlphaComponent(color.cgColor.alpha) : color, width: min(range.upperBound, max(range.lowerBound,width * factor)))
    }

    // Display the full drawing even when it came from a larger studio or
    // the device was rotated. Keep the saved points at their original scale.
    func fit(_ size: CGSize) {
        guard size.width > 40, size.height > 40 else { return }
        let bounds = canvas.drawing.bounds
        let x = bounds.isEmpty ? 1 : size.width / max(1,bounds.maxX + 6)
        let y = bounds.isEmpty ? 1 : size.height / max(1,bounds.maxY + 6)
        canvas.minimumZoomScale = 0.05
        canvas.maximumZoomScale = 1
        canvas.zoomScale = min(1, x, y)
        canvas.contentOffset = .zero
    }
}

struct DrawingCanvas: View {
    let document: DrawingDocument
    let brush: Brush
    let color: UIColor
    let width: CGFloat
    var body: some View {
        GeometryReader { geo in
            PencilSurface(document:document,brush:brush,color:color,width:width)
                .onChange(of:geo.size, initial:true) { _, size in document.fit(size) }
        }
    }
}

private struct PencilSurface: UIViewRepresentable {
    let document: DrawingDocument
    let brush: Brush
    let color: UIColor
    let width: CGFloat
    func makeUIView(context: Context) -> PKCanvasView { document.canvas }
    func updateUIView(_ uiView: PKCanvasView, context: Context) { document.configure(brush, color, width) }
}

struct PaperPad: View {
    @ObservedObject var doc: DrawingDocument
    var colors = false
    @State private var brush = Brush.ink
    @State private var selected = 0
    @State private var width = 3.0
    @State private var density=1.0
    private let tints = [0x2B2927,0x731C2E,0xAE4544,0xDF8250,0xE2B53A,0x679464,
                         0x226862,0x476992,0x423D77,0x925884,0x906C51,0xFBFAF4]
    private func tint(_ index: Int) -> UIColor {
        let value = tints[index]
        return UIColor(red: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
                       blue: CGFloat(value & 255) / 255, alpha: 1)
    }
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                if colors {
                    ForEach(Brush.basic, id: \.self) { tool in
                        Button { brush = tool } label: {
                            InkGlyph(tool.symbol).frame(width: 38, height: 38)
                                .foregroundStyle(InkMode.active && tool == brush ? Color.white : Color.primary)
                                .background(brush == tool ? Color.primary.opacity(InkMode.active ? 1:0.12) : .clear, in: RoundedRectangle(cornerRadius:InkMode.active ? 1:18))
                        }.accessibilityLabel(tool.rawValue)
                    }
                    Slider(value: $width, in: 1...8, step: 0.5).frame(maxWidth: 140).accessibilityLabel("Толщина")
                }
                Spacer()
                Button { doc.undo() } label: { InkGlyph("arrow.uturn.backward") }
                    .disabled(!doc.canUndo).accessibilityLabel("Отменить штрих")
                Button { doc.redo() } label: { InkGlyph("arrow.uturn.forward") }
                    .disabled(!doc.canRedo).accessibilityLabel("Вернуть штрих")
                Button { doc.clear() } label: { InkGlyph("trash") }
                    .disabled(doc.empty).accessibilityLabel("Очистить рисунок")
            }.frame(height: 42)
            if colors && InkMode.active { HStack {Text("Плотность"); Slider(value:$density,in:0.1...1)} }
            if colors && !InkMode.active {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(tints.indices, id: \.self) { i in
                            Button { selected = i; if brush == .erase { brush = .ink } } label: {
                                Circle().fill(Color(uiColor: tint(i))).frame(width: 29, height: 29)
                                    .padding(3).overlay(Circle().stroke(.primary.opacity(i == selected ? 0.9 : 0.12),
                                                                       lineWidth: i == selected ? 2 : 0.5))
                            }.buttonStyle(.plain).accessibilityLabel("Цвет \(i + 1)")
                        }
                    }.padding(3)
                }
            }
            DrawingCanvas(document: doc, brush: brush, color: tint(selected).withAlphaComponent(density), width: width)
                .background(Color(red: 0.966, green: 0.952, blue: 0.904))
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(.secondary.opacity(0.33)))
        }
    }
}

struct StickerEditor: View {
    let mark: Annotation?
    let move: (() -> Void)?
    let save: (Data) -> Void
    let remove: () -> Void
    @StateObject private var doc: DrawingDocument
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper
    @State private var problem: String?
    let title: String
    @State private var browse = false
    @State private var chosen: Data?
    init(mark: Annotation?, initial: Data? = nil, title: String = "Рисунок-стикер", move: (() -> Void)? = nil, save: @escaping (Data) -> Void, remove: @escaping () -> Void) {
        self.move = move
        self.title = title
        self.mark = mark
        self.save = save
        self.remove = remove
        _doc = StateObject(wrappedValue: DrawingDocument(initial: initial ?? mark?.sticker))
    }
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button("Отмена") { dismiss() }
                Spacer()
                Text(title).font(.system(.title3, design: .serif))
                Spacer()
                Button(mark == nil && title == "Рисунок-стикер" ? "Разместить" : "Сохранить") {
                    let data = doc.canvas.drawing.dataRepresentation()
                    guard data.count < 2_500_000 else { problem = "Слишком много штрихов. Упростите рисунок."; return }
                    save(data)
                    dismiss()
                }.bold().disabled(doc.empty)
            }
            if let data=mark?.sticker, let photo=UIImage(data:data) {
                Image(uiImage:photo).resizable().scaledToFit().frame(maxHeight:340)
            } else { PaperPad(doc: doc, colors: true) }
            if title == "Рисунок-стикер" {
                LocalPicture(title:"Фото с iPad") { image in
                    guard let data=image.jpegData(compressionQuality:0.8),data.count < 2_500_000 else {problem="Слишком большое фото";return}
                    save(data);dismiss()
                }.disabled(mark == nil && !doc.empty)
                Text("На странице удерживайте стикер для перемещения. Двумя пальцами изменяйте размер и поворачивайте.").font(.footnote)
            }
            if let problem { Text(problem) }
            if mark == nil {
                Button { browse = true } label: { Label("Из скетчей",systemImage:"square.stack") }
                    .buttonStyle(.bordered).disabled(!doc.empty)
            }
            if let move {
                Button {move();dismiss()} label:{Label("Переместить текущий стикер",systemImage:"arrow.up.and.down.and.arrow.left.and.right")}
                    .buttonStyle(.bordered)
            }
            if mark != nil {
                Button("Убрать со страницы", role: .destructive) { remove(); dismiss() }
            } else if title == "Рисунок-стикер" {
                Text("После рисования коснитесь страницы там, где хотите оставить стикер.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(24).printed(on: paper)
        .sheet(isPresented:$browse, onDismiss:{
            guard let data = chosen else { return }
            chosen = nil
            guard data.count < 2_500_000 else { problem = "Слишком много штрихов для стикера."; return }
            save(data)
            dismiss()
        }) {
            SketchGallery { chosen = $0 }
        }
    }
}

struct HandwrittenQuestion: View {
    let passage: Passage
    let send: (String) -> Void
    @StateObject private var doc = DrawingDocument()
    @State private var text = ""
    @State private var status = ""
    @State private var working = false
    @State private var variants = [String]()
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = Paper.paper

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Отмена") { dismiss() }
                Spacer()
                Button("Спросить") { send(text); dismiss() }.bold()
                    .disabled(working || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("«\(passage.text)»").lineLimit(2).font(.system(.title3, design: .serif))
            WritingLanguage().disabled(working)
            PaperPad(doc: doc).frame(minHeight: 125)
            HStack {
                Button("Распознать почерк") { recognize() }.buttonStyle(.bordered)
                    .disabled(doc.empty || working)
                if working { ProgressView() } else { WritingChoices(options:variants,text:$text) }
            }
            if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
            TextField("Напишите пальцем выше или введите вопрос здесь", text: $text, axis: .vertical)
                .lineLimit(2...5).textFieldStyle(.roundedBorder)
            Text("Проверьте текст перед отправкой. Сервис получит вопрос, отрывок, предшествующий текст и часть прошлого ответа. Рисунок останется на iPad.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(24).printed(on: paper)
    }

    private func recognize() {
        let drawing = doc.canvas.drawing
        guard !drawing.bounds.isEmpty else { return }
        let area = drawing.bounds.insetBy(dx: -16, dy: -16)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: area.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: area.size))
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                drawing.image(from: area, scale: 2).draw(at: .zero)
            }
        }
        working = true
        status = ""
        Task {
            variants = await WrittenText.options(image).map { String($0.prefix(600)) }
            let result = variants.first ?? ""
            working = false
            if result.isEmpty { status = "Не удалось прочитать. Попробуйте раздельные печатные буквы или клавиатуру." }
            else { text = String(result.prefix(600)); status = "Проверьте, правильно ли прочитаны слова." }
        }
    }
}
