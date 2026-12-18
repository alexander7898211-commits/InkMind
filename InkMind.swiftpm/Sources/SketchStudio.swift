import SwiftUI
import PencilKit
import Photos
import UniformTypeIdentifiers

private struct PNGFile: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    let png: Data
    init(_ data: Data) { png = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        png = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:png) }
}

struct SketchStudio: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var doc: DrawingDocument
    @State private var item: SketchItem
    private let originalTitle: String
    @State private var brush = Brush.fountain
    @State private var expanded = false
    @State private var color = Color(red:0.23,green:0.18,blue:0.16)
    @State private var width = 3.0
    @State private var strength = 0.88
    @AppStorage("studio.palette") private var palette = 0
    @AppStorage("studio.swatches") private var personal = "7A2036,242B3B,D4B167,688572"
    @State private var notice: String?
    @State private var discard = false
    @State private var exporting = false
    @State private var busy = false
    @State private var png: PNGFile?
    @AppStorage("paper") private var paper = Paper.paper
    @FocusState private var naming: Bool

    init(item: SketchItem, data: Data?) {
        _doc = StateObject(wrappedValue:DrawingDocument(initial:data))
        _item = State(initialValue:item)
        originalTitle = item.title
    }

    private static let sets = [
        [0x242123,0x681B2B,0xBD3447,0xDD6C3D,0xE6B840,0x739449,0x38776B,0x397398,0x263B6A,0x715289,0x9E5789,0x815C44,0xFFFFFF],
        [0x202B29,0x3D535C,0x54776D,0x67874A,0x9B9D64,0xD5B66D,0xBD7E49,0x9F4736,0x683A2D,0x745855,0x593F54,0x362F33],
        [0xACADC1,0xB0D1D7,0x96B7DE,0xBCAEDA,0xE0B8D7,0xECA9A9,0xF9BE92,0xF7DB85,0xF2E7BC,0xB2CC90,0x9CC8AA,0xAAC0B7]
    ]
    private var custom: [Int] { personal.split(separator:",").compactMap { Int($0,radix:16) } }
    private var colors: [Int] { Self.sets.indices.contains(palette) ? Self.sets[palette] : custom }
    private func tint(_ code: Int) -> Color {
        Color(red:Double(code >> 16)/255, green:Double(code >> 8 & 255)/255, blue:Double(code & 255)/255)
    }
    private var currentColor: Int {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a)
        func byte(_ value: CGFloat) -> Int { Int((min(1,max(0,value))*255).rounded()) }
        return byte(r) * 65536 + byte(g) * 256 + byte(b)
    }
    private func toggleColor(_ value: Int) {
        var set = custom
        if let n = set.firstIndex(of:value) { set.remove(at:n) }
        else { set.append(value) }
        personal = set.map { String(format:"%06X",$0) }.joined(separator:",")
        palette = 3
    }

    private var name: String {
        let title = item.title.trimmingCharacters(in:.whitespacesAndNewlines)
        return title.isEmpty ? "Скетч" : title
    }
    var body: some View {
        VStack(spacing: expanded ? 0 : 10) {
            if !expanded {
            navigation
            Hairline()
            tools
            if brush == .erase { EraserPicker() }
            else {
                controls
                if !InkMode.active { swatches }
            }
            }
            DrawingCanvas(document:doc,brush:brush,color:UIColor(color).withAlphaComponent(strength),
                          width:width * (0.65 + 0.35 * strength))
                .background(Color.white).clipShape(RoundedRectangle(cornerRadius:expanded ? 0 : 10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(paper.print.opacity(0.23),lineWidth:0.6))
            if !expanded { Text(brush == .erase ? "Выберите удаление целого штриха или стирание только под пальцем." : "Нажим меняет плотность и ширину штриха.")
                .font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(.horizontal,expanded ? 0 : 18).padding(.vertical,expanded ? 0 : 12)
            .ignoresSafeArea(.container, edges: expanded ? .all : [])
            .overlay { if expanded { DrawingFocus(doc: doc, brush: $brush, expanded: $expanded) } }
            .statusBarHidden(expanded).printed(on:paper)
            .interactiveDismissDisabled()
            .alert("Скетчи",isPresented:Binding(get:{ notice != nil },set:{ if !$0 { notice = nil } })) {
                Button("Готово") { notice = nil }
            } message: { Text(notice ?? "") }
            .confirmationDialog("Закрыть без сохранения?",isPresented:$discard,titleVisibility:.visible) {
                Button("Закрыть без сохранения",role:.destructive) { dismiss() }
                Button("Продолжить рисовать",role:.cancel) {}
            }
            .fileExporter(isPresented:$exporting,document:png,contentType:.png,
                          defaultFilename:name.replacingOccurrences(of:"/",with:"-")) { result in
                png = nil
                if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                    notice = error.localizedDescription
                }
            }
    }

    private var navigation: some View {
        HStack(spacing:18) {
            Button("Закрыть") {
                if doc.version > 0 || item.title != originalTitle { discard = true } else { dismiss() }
            }
            TextField("Название скетча",text:$item.title).focused($naming)
                .font(.system(.title3,design:.serif)).multilineTextAlignment(.center).submitLabel(.done)
            Button { naming = false; expanded = true } label: {
                InkGlyph("arrow.up.left.and.arrow.down.right").frame(width: 42, height: 42)
            }.accessibilityLabel("Рисовать на весь экран")
            if busy { ProgressView() }
            Menu {
                Button { export(photo:false) } label: { Label("PNG в «Файлы»",systemImage:"folder") }
                if Bundle.main.object(forInfoDictionaryKey:"NSPhotoLibraryAddUsageDescription") != nil {
                    Button { export(photo:true) } label: { Label("Сохранить в «Фото»",systemImage:"photo") }
                }
            } label: { InkGlyph("square.and.arrow.up").frame(width:42,height:42) }
                .disabled(doc.empty || busy).accessibilityLabel("Экспорт")
            Button("Сохранить") {
                do {
                    item.title = name
                    try SketchStore.shared.save(item,drawing:doc.canvas.drawing.dataRepresentation())
                    dismiss()
                } catch { notice = error.localizedDescription }
            }.bold().disabled(doc.empty || busy)
        }
    }

    private var tools: some View {
        HStack(spacing:12) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:6) {
                    ForEach(Brush.studio,id:\.self) { tool in
                        Button { brush = tool; naming = false } label: {
                            VStack(spacing:4) {
                                InkGlyph(tool.symbol).font(.system(size:19))
                                Text(tool.rawValue).font(.caption2).lineLimit(1)
                            }.padding(.horizontal,7).frame(minWidth:56,minHeight:52)
                                .foregroundStyle(brush == tool ? paper.color : paper.print)
                                .background(brush == tool ? paper.print : .clear,in:RoundedRectangle(cornerRadius:InkMode.active ? 0:7))
                        }.buttonStyle(.plain)
                    }
                }
            }
            Button { doc.undo() } label: { InkGlyph("arrow.uturn.backward").frame(width:32,height:44) }
                .disabled(!doc.canUndo).accessibilityLabel("Отменить")
            Button { doc.redo() } label: { InkGlyph("arrow.uturn.forward").frame(width:32,height:44) }
                .disabled(!doc.canRedo).accessibilityLabel("Вернуть")
            Button { doc.clear() } label: { InkGlyph("trash").frame(width:32,height:44) }
                .disabled(doc.empty).accessibilityLabel("Очистить")
        }
    }

    private var controls: some View {
        HStack(spacing:12) {
            Text("Толщина \(width,format:.number.precision(.fractionLength(1)))").monospacedDigit()
            Slider(value:$width,in:0.5...14,step:0.5).accessibilityLabel("Толщина")
            Text("Нажим \(Int((strength*100).rounded())) %").monospacedDigit()
            Slider(value:$strength,in:0.1...1,step:0.02).accessibilityLabel("Нажим")
            Capsule().fill((InkMode.active ? Color.black : color).opacity(strength)).frame(width:39,height:width * 1.5)
        }.font(.subheadline).disabled(brush == .erase)
    }

    private var swatches: some View {
        HStack(spacing:10) {
            Picker("Палитра",selection:$palette) {
                Text("Классика").tag(0)
                Text("Природа").tag(1)
                Text("Пастель").tag(2)
                Text("Мои цвета").tag(3)
            }.pickerStyle(.menu)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(colors,id:\.self) { code in
                        Button { color = tint(code); if brush == .erase { brush = .ink } } label: {
                            Circle().fill(tint(code)).frame(width:30,height:30).padding(3)
                                .overlay(Circle().stroke(paper.print.opacity(code == currentColor ? 1 : 0.14),
                                                         lineWidth:code == currentColor ? 2 : 0.5))
                        }.buttonStyle(.plain).accessibilityLabel(String(format:"Цвет %06X",code))
                    }
                    if colors.isEmpty { Text("Выберите оттенок и нажмите +").font(.caption) }
                }.padding(2)
            }
            ColorPicker("Смешать цвет",selection:$color,supportsOpacity:false).labelsHidden()
            Button { toggleColor(currentColor) } label: {
                InkGlyph(custom.contains(currentColor) ? "minus.circle" : "plus.circle").frame(width:40,height:42)
            }.accessibilityLabel(custom.contains(currentColor) ? "Убрать из моих цветов" : "Добавить в мои цвета")
        }
    }

    private func export(photo: Bool) {
        let drawing = doc.canvas.drawing
        busy = true
        Task {
            defer { busy = false }
            let image = await Task.detached(priority:.userInitiated) {
                SketchRenderer.image(drawing,limit:3000,paper:true)
            }.value
            guard let image else { notice = "Не удалось создать изображение."; return }
            if !photo {
                guard let data = image.pngData() else { notice = "Не удалось создать PNG."; return }
                png = PNGFile(data)
                exporting = true
                return
            }
            let access = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
            guard access == .authorized || access == .limited else {
                notice = "Разрешите InkMind добавлять снимки в настройках iPad или сохраните PNG в «Файлы»."
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    _ = PHAssetChangeRequest.creationRequestForAsset(from:image)
                }
                notice = "Рисунок добавлен в «Фото»."
            } catch { notice = error.localizedDescription }
        }
    }
}
