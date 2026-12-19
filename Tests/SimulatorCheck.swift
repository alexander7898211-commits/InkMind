#if INK_CHECK && targetEnvironment(simulator)
import UIKit
import SwiftUI

// Drives the shipped views with a new, offline simulator library.
struct SimulatorMenuCheck: View {
    let library:Library
    @State private var section = "shelf"
    @State private var playing = MergeGame()
    @State private var puzzle: SudokuGame?
    @State private var example = PadFile()
    @StateObject private var catalog = ClassicStore()
    @StateObject private var alternate = FlibustaStore()
    @StateObject private var job = PDFJob()
    @StateObject private var journal = GameJournal()
    private var book:Book? {library.books.first(where:{$0.title == "Смотритель приливов"}) ?? library.books.first}
    @ViewBuilder private var scene: some View {
        switch section {
        case "catalog":
            ClassicShop(store:catalog,flibusta:alternate,library:library,read:{_ in})
        case "convert": PDFConverter(job:job,library:library)
        case "read","paper":
            if let book {Reader(book:book)}
        case "marks","xray":
            if let book {
                BookNavigation(book:book,index:0,visible:NSRange(location:0,length:200),marks:Marks(book),
                    tab:section == "marks" ? .marks:.entities,figure:"",jump:{_,_ in})
            }
        case "ai":AISettings()
        case "pad":PadEditor(pad:example)
        case "sketch":SketchStudio(item:SketchItem(title:"На мысе"),data:nil)
        case "sync":NavigationStack{ExchangePage(library:library)}
        case "family":FamilyShelf(library:library)
        case "levels":SudokuPage(journal:journal,exit:{})
        case "sudoku":
            if let game = puzzle {
                SudokuPlay(game:game,current:{puzzle},back:{},update:{puzzle=$0},write:{puzzle=$0},next:{})
                    .buttonStyle(.plain).printed(on:.paper)
            }
        case "merge":
            MergePlay(game:playing,bestScore:playing.score,bestTile:playing.cells.max() ?? 2,back:{},update:{playing=$0})
                .buttonStyle(.plain).printed(on:.paper)
        default:LibraryMenu(library:library)
        }
    }

    var body: some View {
        ZStack {scene.id(section)}
            .environment(\.locale,Locale(identifier:"ru_RU"))
            .background(PaperStock(paper:.paper).ignoresSafeArea())
            .task {await runFilm()}
    }

    @MainActor private func populate() async {
        UserDefaults.standard.set(4,forKey:"shelfColumns")
        let texts=[
            ("Тёплый ветер","Анна Луговая","Проза"),
            ("Бумажные города севера","Антон Крон","Путешествия"),
            ("Письма из гавани","Вера Озерова","Письма"),
            ("На краю света","Арсений Волин","Роман"),
            ("Звёздный атлас","Лев Невский","Наука"),
            ("Течение","Софья Ладина","Проза"),
            ("За горизонтом","Марк Ветров","Путешествия")]
        for (i,t) in texts.enumerated() {
            let item=Classic(id:90001+i,path:"",title:t.0,author:t.1,genre:t.2,words:70,bytes:0,digest:"")
            let text="Глава I\n\nЛида снова увидела маяк. У самого берега, там, где кончался причал, покачивалась лодка.\n\nВечером море изменило цвет. Смотритель молча раскрыл старую карту и протянул ей карандаш.\n\nГлава II\n\nЗдесь начиналась новая история."
            try? await library.addClassic(item,text:text,cover:ClassicCover.jpeg(item))
        }
        guard let book else{return}
        library.opened(book)
        let words=[("Мыс","Участок суши, выступающий в море."),("Отлив","Периодическое понижение уровня воды в море."),("Астролябия","Старинный прибор для измерения высоты светил над горизонтом.")]
        for (term,definition) in words {
            Vocabulary.shared.collect(Note(key:term,text:term,question:ReadingAction.explain.rawValue,answer:definition),book:book)
        }
        var life=ReadingLife()
        var records = [UUID:ReadingRecord]()
        for j in 0..<32 where j%7 != 5 {
            let d=Date().addingTimeInterval(-Double(j)*86400)
            let n=12+(j*19+6)%37
            let b=library.books[j%library.books.count]
            life.add(d,seconds:Double(n*58),pages:n,words:n*174,session:true)
            var rec=records[b.id] ?? ReadingRecord()
            for _ in 0..<n {
                rec.recordTime(58,day:ReadingLife.key(d))
                rec.pace(units:1000,duration:58,forward:true)
            }
            records[b.id]=rec
        }
        _=life.unlock(Date())
        try? StudioDisk.save(life,to:StudioDisk.root.appendingPathComponent("activity.json"))
        ReadingActivity.shared.reload()
        for (i,b) in library.books.enumerated() {
            if let rec=records[b.id] {try? StudioDisk.save(rec,to:b.recordFile)}
            let txt=(try? String(contentsOf:b.section(0),encoding:.utf8)) ?? ""
            let opts=b.id == book.id ? ["из воды показалась старая мостовая","Лида нашла её на пути к маяку","имена звёзд"] : ["Лида снова увидела маяк","Смотритель молча раскрыл старую карту"]
            let marks=Marks(b)
            for (j,key) in opts.enumerated(){
                let range=(txt as NSString).range(of:key)
                if range.location==NSNotFound {continue}
                var mark=Annotation(section:0,range:range,quote:key,tool:j == 0 ? .highlight:.underline,pigment:j == 0 ? .ochre:.indigo)
                mark.comment = ["Море отступает","Дорога к маяку","Карта неба"][(i+j)%3]
                mark.date=Date()
                marks.save(mark)
            }
        }
        let pads=["Дневник чтения","Цитаты","На полях","Морские истории"]
        for (i,title) in pads.enumerated(){
            var p=PadFile()
            p.title=title;p.coverFinish=i;p.elastic=true
            p.coverSeal=["book","quote.opening","pencil","sailboat"][i]
            p.group="Личное"
            var titleRow=PageElement(.title)
            titleRow.cells=[["Смотритель приливов"]]
            var body=PageElement(.quote)
            body.cells=[["Не опоздай к приливу."]]
            var table=PageElement(.table)
            table.cells=[["Герой","Место","Находка"],["Лида","Мостовая","Астролябия"],["Смотритель","Маяк","Карта звёзд"]]
            var todo=PageElement(.tasks)
            todo.cells=[["Выписать слова"],["Нарисовать маяк"],["Найти параллели"]]
            todo.done.insert(0)
            p.pages[0].layout=PageLayout(elements:[titleRow,body,table,todo])
            p.pages.append(PadPage(style:.lined))
            p.pages.append(PadPage(style:.dots))
            PadStore.shared.save(p)
            if i==0 {example=p}
        }
        let wall=WallStore.shared
        if library.books.count>2 {
            wall.put(.book(library.books[1]))
            wall.put(WallObject(caption:"Что скрывает море?",kind:"Мысль"))
            wall.put(.book(library.books[2]))
            wall.put(WallObject(caption:"Лида",kind:"Персонаж"))
            wall.put(WallObject(caption:"Маяк на мысе",kind:"Стикер",stickerColor:1))
            wall.update { board in
                let list=board.items
                guard list.count>=5 else{return}
                for (a,b) in [(0,1),(0,3),(3,1),(1,4),(1,2),(4,2)] {
                    board.threads.append(ThreadLink(from:list[a].id,to:list[b].id))
                }
            }
        }
        if let file=Bundle.main.url(forResource:"Sudoku",withExtension:"txt"),let data=try? Data(contentsOf:file),let pack=try? SudokuPack(data:data) {
            puzzle=try? pack.puzzle(level:3,index:1)
        }
        var board=MergeGame()
        for _ in 0..<16 {
            for dir in [MergeGame.Direction.left,.up,.right,.down] {_=board.move(dir)}
        }
        playing=board
        job.book=Book(title:"Морские истории",author:"Вера Озерова",format:"PDF",count:128)
        await catalog.load()
    }

    @MainActor private func runFilm() async {
        try? await Task.sleep(for:.milliseconds(850))
        guard let scene = UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).first,
              let window = scene.windows.first(where:{$0.isKeyWindow}) else{return}
        func wait(_ ms:Int) async {try? await Task.sleep(for:.milliseconds(ms))}
        func shot(_ name:String) {
            let f=UIGraphicsImageRendererFormat();f.scale=1.5
            let data=UIGraphicsImageRenderer(bounds:window.bounds,format:f).pngData{_ in
                window.drawHierarchy(in:window.bounds,afterScreenUpdates:true)
            }
            try? data.write(to:URL.documentsDirectory.appendingPathComponent("film-"+name+".png"),options:.atomic)
        }
        func route(_ key:String,_ delay:Int=1100) async {
            section=key
            await wait(delay);shot(key)
        }
        await wait(1500)
        scene.requestGeometryUpdate(.iOS(interfaceOrientations:.landscapeRight))
        await populate()
        await wait(2100);shot("library")
        for (i,key) in ["shelf","calendar","notebooks","words","connections","cabinet","stats","games","prefs"].enumerated() {
            NotificationCenter.default.post(name:Notification.Name("sim.section"),object:i)
            await wait(i==5 ? 2100:1250)
            shot(key)
        }
        await route("shelf")
        NotificationCenter.default.post(name:Notification.Name("sim.section"),object:0)
        await wait(720)
        NotificationCenter.default.post(name:InkMode.toggle,object:nil)
        await wait(1900);shot("eink")
        if InkMode.active {InkMode.change()}
        await wait(600)
        await route("catalog",2200)
        await route("convert")
        await route("pad",1600)
        await route("levels",1850)
        await route("sudoku")
        await route("merge")
        await route("ai")
        await route("sync")
        await route("family")
        await route("marks")
        await route("xray",1800)
        await route("sketch")
        await route("read",740)
        await wait(7300);shot("answer")
        await route("shelf",650)
        if !InkMode.active {InkMode.change()}
        await route("paper",720)
        await wait(6100);shot("type")
        shot("done")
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
