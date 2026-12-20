#if INK_CHECK && targetEnvironment(simulator)
import UIKit
import SwiftUI

// Only compiled for the simulator. The third frame stresses the top edge of
// the real library with a second inset like a window's title bar.
struct SimulatorMenuCheck:View {
    let library:Library
    @State private var windowed = false
    @State private var mind = false

    var body:some View {
        Group { LibraryMenu(library:library,initialTab:mind ? 5 : 0).id(mind) }
            .environment(\.locale,Locale(identifier:"ru_RU"))
            .padding(.top,windowed ? 36:0)
            .background(PaperStock(paper:.paper).ignoresSafeArea())
            .task { await captureMenu() }
    }

    @MainActor private func captureMenu() async {
        do {
            try await Task.sleep(for:.seconds(2))
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
                  let window = scene.windows.first(where:{ $0.isKeyWindow }) else { return }
            let layouts:[(String,UIInterfaceOrientationMask)] = [
                ("portrait",.portrait),("landscape",.landscapeRight),("window",.landscapeRight),("map",.landscapeRight),("drag",.landscapeRight),("split",.landscapeRight),("swapped",.landscapeRight),("sand",.landscapeRight),("ink",.portrait)
            ]
            func findMap(_ view: UIView) -> OrbitView? {
                if let map = view as? OrbitView { return map }
                for child in view.subviews {
                    if let map = findMap(child) { return map }
                }
                return nil
            }
            for (name,mask) in layouts {
                windowed = name == "window"
                if name == "map" {
                    let store = MindStore.shared
                    let wall = WallObject(caption:"Бумажный корабль")
                    precondition(WallStore.shared.put(wall))
                    store.addWalls()
                    store.addWalls()
                    precondition(store.space.notes.filter { $0.id == wall.id }.count == 1)
                    precondition(WallStore.shared.current.items.contains { $0.id == wall.id })
                    var sample = MindSpace()
                    let titles = ["Северный свет","Фотография","Карта путешествия","Архитектура","Звёздный атлас","Дом у моря","Школа дизайна","Атлас облаков","Физика света","Библиотека","Открытия","Книжный клуб","Космос","Дневник","Астрономия","Эскиз маяка","Океан","Съёмка на рассвете","Весна","Экспедиция","Наблюдения","Спектр","Телескоп","План на лето","Волны","Горизонт","Старинный порт","Поездка","Побережье","Путеводитель","Созвездия","Мастерская","Туман"]
                    for (i,title) in titles.enumerated() {
                        let id = UUID(uuidString:String(format:"00000000-0000-0000-0000-%012d",i+1))!
                        var note = MindNote(id:id,title:title,kind:sample.kinds[i%10].name)
                        if i > 0 { note.links = [MindArc(target:sample.notes[(i-1)/2].id,label:"Связано")] }
                        if i > 6 && i%4 == 0 { note.links.append(MindArc(target:sample.notes[i-2].id,label:"Источник")) }
                        sample.notes.append(note)
                    }
                    for (i,title) in ["Палитра","Время","Объектив","Компас","Погода","Фонарь","Свет","Тень"].enumerated() {
                        let head = i < 3 ? 17 : i < 6 ? 26 : 15
                        let child = MindNote(title:title,kind:sample.kinds[i].name,branchOf:sample.notes[head].id)
                        sample.notes.append(child)
                    }
                    let trip = MindDirectory(name:"Путешествия")
                    let sea = MindDirectory(name:"Побережье",parent:trip.id)
                    let journal = MindDirectory(name:"Дневник")
                    precondition(sample.setFolder(trip) && sample.setFolder(sea) && sample.setFolder(journal))
                    for i in sample.notes.indices {
                        sample.notes[i].folderID = i == 17 || i == 26 || i == 15 ? sea.id : (i % 3 == 0 ? trip.id : journal.id)
                    }
                    sample.notes[17].text = "Выйти к воде до рассвета, пока над морем держится туман.\n\nВзять штатив и проверить, откуда виден маяк.\n\n[Карта берега](https://example.org/)"
                    precondition(store.change { space in space.notes = sample.notes; space.folders = sample.folders })
                    store.reload()
                    precondition(store.index.nodes.count == sample.notes.count)
                    precondition(store.index.links.count == sample.notes.count-1+7)
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mind-test")
                    let assets = store.assets
                    func sync(_ space: MindSpace) async throws -> MindSpace {
                        let result = try await Task.detached { try MindFolder.run(dir,space:space,assets:assets) }.value
                        UserDefaults.standard.set(result.2.prior,forKey:result.2.key)
                        return result.0
                    }
                    var round = try await sync(sample)
                    let folder = dir.appendingPathComponent("InkMind-Mind")
                    let doc = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).first { $0.pathExtension == "md" }!
                    let pc = "Новая версия с ПК"
                    try pc.write(to:doc,atomically:true,encoding:.utf8)
                    round = try await sync(round)
                    precondition(round.notes.count == sample.notes.count+1)
                    round = try await sync(round)
                    let check = try String(contentsOf:doc,encoding:.utf8)
                    precondition(check == pc && round.notes.count == sample.notes.count+1)
                    print("Mind: legacy migration, space restore and PC edit round trip passed")
                    mind = true
                }
                if name == "drag" {
                    guard let map = findMap(window) else { preconditionFailure("Missing map") }
                    try await map.checkDrag(MindStore.shared.space.notes[17].id)
                }
                if name == "split" {
                    guard let map = findMap(window) else { preconditionFailure("Missing map after drag") }
                    map.checkRelease()
                    for _ in 0..<60 {
                        if MindStore.shared.space.graphPositions != nil { break }
                        try await Task.sleep(for:.milliseconds(100))
                    }
                    precondition(MindStore.shared.space.graphPositions?.count == 41)
                    let note = MindStore.shared.space.notes[17]
                    precondition(MindStore.shared.space.path(to:note.folderID).count == 2)
                    NotificationCenter.default.post(name:Notification.Name("MindTestOpen"),object:note.id)
                }
                if name == "swapped" {
                    precondition(MindStore.shared.editor != nil && MindStore.shared.flushEditor())
                    let note = MindStore.shared.space.notes[17]
                    NotificationCenter.default.post(name:Notification.Name("MindTestEdit"),object:note.text+"\n\nСверить маршрут с [[Карта путешествия]].")
                    NotificationCenter.default.post(name:Notification.Name("MindTestSwap"),object:nil)
                }
                if name == "sand" {
                    let store = MindStore.shared
                    let note = store.space.notes[17]
                    precondition(note.text.contains("[[Карта путешествия]]"))
                    precondition(store.index.outgoing[note.id]?.contains { $0.to == store.space.notes[2].id } == true)
                    precondition(store.change(reindex:false) { $0.layout.backgroundRGB = 0xEDE9DF })
                }
                if name == "ink" && !InkMode.active { InkMode.change() }
                scene.requestGeometryUpdate(.iOS(interfaceOrientations:mask))
                try await Task.sleep(for:.seconds(2))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let image = UIGraphicsImageRenderer(bounds:window.bounds,format:format).pngData { _ in
                    window.drawHierarchy(in:window.bounds,afterScreenUpdates:true)
                }
                try image.write(to:URL.documentsDirectory.appendingPathComponent("menu-"+name+".png"),options:.atomic)
            }
        } catch { print("Menu capture failed",error) }
    }
}

#if STANDALONE_LAYOUT
// Run UIKit layout directly inside the simulator runtime. This does not need
// SpringBoard to finish the first-login migration on a fresh CI host.
extension InkMindApp {
    @MainActor
    static func main() {
        do {
            let output = URL(fileURLWithPath: CommandLine.arguments[1])
            try SimulatorCheck.checkPictures(destination: output)
            print("Verified two page sizes, image positions and character ranges")
        } catch { preconditionFailure("Inline picture fixture failed: \(error)") }
    }
}
#endif

@MainActor
enum SimulatorCheck {
    private static var captured = Set<String>()

    static func sample(_ book: Book) -> Passage? {
        if captured.insert("08-inline").inserted {
            do { try checkPictures() }
            catch { preconditionFailure("Inline picture fixture failed: \(error)") }
        }
        guard let text = try? String(contentsOf: book.section(0), encoding: .utf8) else { return nil }
        let range = (text as NSString).range(of: "астролябия")
        guard range.location != NSNotFound else { return nil }
        return Passage(range: range, text: "астролябия", context: "", action: .explain)
    }

    // Only the new UUID folder is used. It is never registered in the library.
    fileprivate static func checkPictures(destination: URL = URL.documentsDirectory.appendingPathComponent("08-inline.png")) throws {
        let fixture = Book(title: "На мысе", author: "", format: "EPUB", count: 1)
        let files = FileManager.default
        let directory = fixture.folder
        precondition(!files.fileExists(atPath: directory.path))
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let natural = CGSize(width: 960, height: 480)
        let image = UIGraphicsImageRenderer(size: natural, format: format).image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor(red: 0.13, green: 0.21, blue: 0.3, alpha: 1).cgColor)
            cg.fill(CGRect(origin: .zero, size: natural))
            cg.setFillColor(UIColor(red: 1, green: 0.85, blue: 0.55, alpha: 1).cgColor)
            cg.fillEllipse(in: CGRect(x: 635, y: 80, width: 140, height: 140))
            for i in 0..<38 {
                cg.fillEllipse(in: CGRect(x: CGFloat((i * 193) % 950), y: CGFloat((i * 97) % 240), width: 4, height: 4))
            }
            cg.move(to: CGPoint(x: 255, y: 112))
            cg.addLine(to: CGPoint(x: 211, y: 150))
            cg.addLine(to: CGPoint(x: 299, y: 150))
            cg.fillPath()
            cg.fill(CGRect(x: 224, y: 158, width: 62, height: 40))
            cg.fill(CGRect(x: 211, y: 206, width: 88, height: 160))
            for i in 0..<8 {
                let step = CGFloat(i)
                cg.setFillColor(UIColor(white: 0.6, alpha: 0.4).cgColor)
                cg.fill(CGRect(x: 0, y: 324 + step * 18, width: 960, height: 3))
                cg.fill(CGRect(x: 634 + step * 4, y: 322 + step * 18, width: 140 - step * 8, height: 7))
            }
        }
        guard let data = image.jpegData(compressionQuality: 0.9) else { throw BookError.invalid }
        for n in 1...2 { try data.write(to: fixture.illustration(n), options: .atomic) }
        precondition(InlinePictures.size(at: fixture.illustration(1)) == natural)
        let text = """
        На мысе

        К вечеру утих ветер. Смотритель поднялся по винтовой лестнице и зажёг фонарь маяка.
        ⟦Иллюстрация 1⟧
        Над морем взошла луна. Далеко за мысом, у самой границы света и тени, показалась маленькая лодка. Смотритель открыл окно и прислушался. Снизу доносился размеренный стук вёсел.
        Он отыскал на полке старую подзорную трубу. На носу лодки белела какая-то птица. Стоило смотрителю прикоснуться к холодной меди, как птица расправила крылья и полетела к берегу.
        На рассвете она уже сидела у него на подоконнике. К её лапе была привязана узкая полоска бересты, исписанная мелкими зелёными буквами. Так писал его брат, который много лет назад ушёл в море на поиски исчезнувшего острова.
        🌙
        ⟦Иллюстрация 2⟧
        К утру лодка достигла берега.
        """
        let style = Typography(paper: .paper, typeface: .georgia, printColor: .graphite,
                               size: 20, spacing: 5, margin: 24, tracking: 0, inlinePictures: true)
        let base = Typesetter.typeset(text, style)
        let markers = PictureLine.find(in: text, available: [1, 2])
        precondition(markers.count == 2)
        var widths = [CGFloat]()
        var sample: Data?
        for page in [CGSize(width: 460, height: 560), CGSize(width: 260, height: 390)] {
            let story = InlinePictures.layout(base, book: fixture, pictures: [1, 2], page: page)
            precondition(story.string == text && story.length == text.utf16.count)
            let spans = Typesetter.pages(story, size: page)
            precondition(spans.count > 1)
            var end = 0, seen = [Int]()
            for span in spans {
                precondition(span.location == end && span.length > 0)
                end = NSMaxRange(span)
                let part = story.attributedSubstring(from: span)
                let sheet = InkSheet(frame: .zero)
                sheet.show(part, range: NSRange(location: 0, length: 0), phase: .still)
                let height = sheet.measure(page.width)
                sheet.frame = CGRect(x: 0, y: 0, width: page.width, height: height)
                part.enumerateAttribute(InlinePictures.key, in: NSRange(location: 0, length: part.length)) { value, range, _ in
                    guard let n = value as? Int else { return }
                    let original = NSRange(location: span.location + range.location, length: range.length)
                    precondition(original == markers[n - 1].range)
                    let paragraph = part.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as! NSParagraphStyle
                    let expected = (page.width - 8) / 2 + 2 * InlinePictures.inset
                    precondition(paragraph.minimumLineHeight == expected && paragraph.maximumLineHeight == expected)
                    let glyph = sheet.layout.glyphIndexForCharacter(at: range.location)
                    let frame = InlinePictures.frame(for: glyph, in: sheet.layout, size: natural, width: page.width)
                    precondition(frame.minX >= 0 && frame.maxX <= page.width && frame.minY >= 0)
                    precondition(frame.maxY <= page.height + 4 && frame.maxY <= height)
                    precondition(abs(frame.midX - page.width / 2) <= 1 && abs(frame.width - 2 * frame.height) <= 1)
                    precondition(abs(frame.width - (page.width - 8)) <= 2)
                    seen.append(n)
                    if n == 1 {
                        widths.append(frame.width)
                        if widths.count == 1 {
                            let size = CGSize(width: page.width + 64, height: page.height + 64)
                            sample = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                                context.cgContext.setFillColor(style.paper.background.cgColor)
                                context.cgContext.fill(CGRect(origin: .zero, size: size))
                                context.cgContext.translateBy(x: 32, y: 32)
                                sheet.layout.drawGlyphs(forGlyphRange: sheet.layout.glyphRange(for: sheet.column),
                                                        at: CGPoint(x: 0, y: 4))
                                image.draw(in: frame)
                            }
                        }
                    }
                }
            }
            precondition(end == story.length && seen == [1, 2])
        }
        precondition(widths[0] > widths[1])
        guard let sample else { throw BookError.invalid }
        try sample.write(to: destination, options: .atomic)
    }

    static func frame(_ view: UIView, phase: InkPlayback.Phase, progress: Double) {
        guard let window = view.window else { return }
        let label: String
        switch phase {
        case .still: label = "01-book"
        case .absorb: label = progress > 0.46 ? "02-selected" : "03-absorb"
        case .reveal:
            if progress >= 1 { label = "07-answer" }
            else if progress >= 0.66 { label = "06-wet" }
            else if progress >= 0.41 { label = "05-letters" }
            else if progress >= 0.26 { label = "04-traces" }
            else { return }
        }
        guard captured.insert(label).inserted else { return }
        DispatchQueue.main.async {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let capture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).pngData { context in
                window.layer.render(in: context.cgContext)
            }
            try? capture.write(to: URL.documentsDirectory.appendingPathComponent(label + ".png"), options: .atomic)
        }
    }
}
#endif
