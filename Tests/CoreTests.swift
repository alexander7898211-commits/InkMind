import Foundation
import CoreGraphics

@main
struct CoreTests {
    static func testActivity() throws {
        var life = ReadingLife()
        let cal = ReadingLife.calendar
        let first = cal.date(from:DateComponents(year:2024,month:2,day:26,hour:12))!
        func date(_ n: Int) -> Date { cal.date(byAdding:.day,value:n,to:first)! }
        life.visit(first)
        precondition(life.streak(first) == 0)
        for i in 0..<100 {
            life.add(date(i),seconds:65,pages:2,words:420,session:true)
            let fresh = life.unlock(date(i))
            if [5,10,20,50,100].contains(i+1) {
                precondition(fresh.contains { $0.id == "streak\(i+1)" })
            }
            precondition(life.unlock(date(i)).isEmpty)
        }
        let stored = try JSONDecoder().decode(ReadingLife.self,from:JSONEncoder().encode(life))
        precondition(stored.total.words == 42000 && stored.total.pages == 200)
        precondition(stored.total.seconds == 6500 && stored.total.sessions == 100)
        precondition(stored.streak(date(100)) == 100 && stored.streak(date(101)) == 0)
        precondition(stored.earned["streak100"] == ReadingLife.key(date(99)))
        precondition(PageSample.wordCount("Три разных слова.") == 3)
        let texts = ["Глава 1\nДлинная глава","Текст без заголовка","Ещё один абзац\nГлава 2\nСекрет"]
        var parts = [Chapter]()
        for (i,s) in texts.enumerated() { parts += Chapter.scan(s,section:i,headings:[]) }
        precondition(parts.count == 2)
        let material = ReadingMaterial.chapter(parts[0],next:parts[1],sections:texts)
        precondition(material.0.contains("Текст без заголовка") && material.0.hasSuffix("абзац") && !material.1)
        let long = String(repeating:"привет 🌳! ",count:1600)
        precondition(ReadingMaterial.chunks(long).joined() == long)
        let a = TopicMatch.keys("Выбор и свободная воля")
        let b = TopicMatch.keys("Ответственность и независимость")
        precondition(TopicMatch.shared(a,b).count >= 2 && TopicMatch.shared(a,[]).isEmpty)
        var pages = PageMap()
        pages.add(section:0,ranges:[NSRange(location:0,length:100), NSRange(location:100,length:100)],length:200)
        pages.add(section:1,ranges:[NSRange(location:0,length:200)],length:200)
        pages.chapters = [Chapter(title:"А",index:0),Chapter(title:"Б",index:1,offset:50)]
        let cache = try PropertyListEncoder().encode(pages)
        let restored = try PropertyListDecoder().decode(PageMap.self,from:cache)
        precondition(restored.chapterRemaining(1) == 150)
        precondition(restored.chapterRemaining(2) == 50)
    }

    static func benchmark() {
        let start = ProcessInfo.processInfo.systemUptime
        let field = ClearingField(size:CGSize(width:810,height:1000),core:CGRect(x:100,y:300,width:550,height:280),
                                  origin:CGPoint(x:320,y:408))
        var bytes = [UInt8](repeating:0,count:1100*890)
        for i in bytes.indices where i % 11 == 0 { bytes[i] = 238 }
        let mask = InkMask(coverage:bytes,width:1100,height:890,lines:8)
        let prepared = ProcessInfo.processInfo.systemUptime
        var check = 0
        for frame in 0..<60 {
            let time = Double(frame)/59
            let sheet = mask.stencil(at:time)
            let cloud = field.stencil(time)
            check += Int(sheet[0]) + Int(cloud[0])
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - prepared
        print("InkBench synthetic 810x1000 60 iterations. Prepare ms", (prepared - start)*1000,
              "CPU mask pair mean ms",elapsed*1000/60,"check",check)
        precondition(check > 0)
    }

    static func testReading() throws {
        var map = PageMap()
        map.add(section:0, ranges:[NSRange(location:0,length:100), NSRange(location:100,length:100)],length:200)
        map.add(section:1, ranges:[NSRange(location:0,length:200)],length:200,leaves:2)
        precondition(map.page(0,99) == 0 && map.page(0,100) == 1 && map.page(1,0) == 2)
        precondition(map.remaining(from:1) == 300 && map.averageLeaf == 100)
        precondition(PageMap.seek(210,width:420,count:101) == 50)
        precondition(PageMap.seek(-8,width:420,count:101,origin:20) == 19)
        precondition(PageMap.seek(8,width:420,count:101,origin:20) == 21)
        precondition(PageMap.seek(-50,width:420,count:101,origin:1) == 0)
        precondition(PageMap.seek(600,width:420,count:101) == 100)
        var record = ReadingRecord()
        record.recordTime(60,day:"d1")
        record.recordTime(200,day:"d1")
        precondition(record.seconds == 60 && record.byDay["d1"] == 60)
        record.pace(units:100,duration:1,forward:true)
        record.pace(units:100,duration:181,forward:true)
        record.pace(units:100,duration:22,forward:false)
        precondition(record.samples == 0)
        record.pace(units:100,duration:30,forward:true)
        precondition(record.pagesPerMinute(map) == nil)
        record.pace(units:200,duration:60,forward:true)
        precondition(abs((record.pagesPerMinute(map) ?? 0) - 2) < 0.001)
        precondition(record.estimate(map.remaining(from:1)) == 2)
        var smaller = PageMap()
        smaller.add(section:0,ranges:[NSRange(location:0,length:50)],length:50)
        precondition(abs((record.pagesPerMinute(smaller) ?? 0) - 4) < 0.001)
        for _ in 0..<18 { record.pace(units:100,duration:30,forward:true) }
        record.pace(units:100,duration:175,forward:true)
        let back = try JSONDecoder().decode(ReadingRecord.self,from:JSONEncoder().encode(record))
        precondition((back.pagesPerMinute(map) ?? 0) > 1.8)
        let question: [CGPoint] = [(0,20),(10,4),(25,0),(45,8),(50,25),(43,38),(25,55),(24,75)]
            .map { CGPoint(x:$0.0,y:$0.1) }
        let heart: [CGPoint] = [(50,22),(25,0),(0,17),(0,42),(50,100),(100,42),(100,17),(75,0),(50,22)]
            .map { CGPoint(x:$0.0,y:$0.1) }
        let oval: [CGPoint] = (0...60).map { n in
            let t = Double(n) * Double.pi / 30
            return CGPoint(x:60 + 56*cos(t), y:38 + 33*sin(t))
        }
        precondition(PageGesture.recognize(heart) == .heart)
        precondition(PageGesture.recognize(question) == .question)
        precondition(PageGesture.recognize(oval) == nil)
        let text = "Вчера.\nОстров 🌴 и море.\nСледующая глава."
        let part = (text as NSString).range(of:"Остров 🌴")
        let visible = NSRange(location:0,length:NSMaxRange(part))
        let selection = try PageGesture.paragraph(text,at:part.location+2,within:visible)
        precondition(selection.text == "Остров 🌴" && selection.context == "Вчера.\n")
        var returning = InkPlayback(.absorb,from:0.4)
        returning.tick(2)
        precondition(abs(returning.fraction - 0.4) < 0.001)
        returning.tick(2.07)
        precondition(returning.fraction > 0 && returning.fraction < 0.4)
        for frame in 1...19 { returning.tick(2.07 + Double(frame)/30) }
        precondition(returning.finished && returning.fraction == 0)
    }

    static func testInk() {
        let field = ClearingField(size: CGSize(width: 720, height: 900),
                                  core: CGRect(x: 150, y: 300, width: 420, height: 190),
                                  origin: CGPoint(x: 230, y: 410))
        let blank = field.stencil(0), erasing = field.stencil(0.55), clear = field.stencil(1)
        precondition(blank.allSatisfy { $0 == 255 })
        precondition(clear.indices.allSatisfy { clear[$0] <= erasing[$0] })
        precondition(clear[0] == 255 && clear.last == 255 && clear.contains(0))
        precondition(erasing != blank && erasing != clear)
        precondition(clear.contains { $0 > 0 && $0 < 255 })
        for y in 120...180 {
            for x in 65...210 { precondition(clear[y * field.width + x] == 0) }
        }
        var prompt = InkPlayback(.absorb)
        prompt.tick(200)
        precondition(prompt.fraction == 1 && !prompt.finished)
        for i in 1...27 { prompt.tick(200 + Double(i) / 30) }
        precondition(prompt.fraction == 0 && !prompt.finished)
        for i in 28...31 { prompt.tick(200 + Double(i) / 30) }
        precondition(prompt.finished)
        // The animation must have a first frame even if the answer was already
        // present when the preview opened, or layout took several seconds.
        var reveal = InkPlayback(.reveal)
        reveal.tick(500)
        precondition(reveal.fraction == 0)
        reveal.tick(510)
        precondition(reveal.fraction > 0 && reveal.fraction < 0.05)
        for i in 1...30 { reveal.tick(510 + Double(i) / 30) }
        precondition((0.4...0.5).contains(reveal.fraction))
        for i in 31...73 { reveal.tick(510 + Double(i) / 30) }
        precondition(reveal.finished && reveal.fraction == 1)
        precondition(InkPlayback(.still).fraction == 1)

        let width = 72, height = 50
        var coverage = [UInt8](repeating: 0, count: width * height)
        // Two separate lines with strokes of varying weights and antialiased edges.
        for top in [2, 27] {
            for y in top..<(top + 18) {
                for x in [9, 23, 37, 51] {
                    for dx in -3...3 {
                        coverage[y * width + x + dx] = abs(dx) == 3 ? 100 : 255
                    }
                }
            }
        }
        let mask = InkMask(coverage: coverage, width: width, height: height)
        let pen = InkMask(coverage: coverage, width: width, height: height, lines: 2)
        let half = pen.stencil(at: 0.45)
        precondition(half.prefix(25 * width).reduce(0) { $0 + Int($1) } < half.suffix(25 * width).reduce(0) { $0 + Int($1) })
        precondition(pen.stencil(at: 1) == mask.stencil(at: 1))
        var previous = mask.stencil(at: 0)
        precondition(previous.allSatisfy { $0 == 255 })
        for frame in 1...30 {
            let current = mask.stencil(at: Double(frame) / 30)
            precondition(current.indices.allSatisfy { current[$0] <= previous[$0] })
            previous = current
        }
        precondition(previous.indices.allSatisfy { previous[$0] == 255 - coverage[$0] })
        let early = mask.stencil(at: 0.35)
        for top in [2, 27] {
            let center = (top + 8) * width + 37
            precondition(early[center] < 255 && early[center] < early[center + 2])
        }
        precondition(early == mask.stencil(at: 0.35))
        let taller = InkMask(coverage: coverage + coverage, width: width, height: height * 2,
                             continuing: mask, progress: 0.35)
        let added = taller.stencil(at: 0)
        precondition(added.prefix(early.count) == early)
        precondition(added.suffix(early.count).allSatisfy { $0 == 255 })
        let final = taller.stencil(at: 1)
        precondition(final.prefix(previous.count) == previous && final.suffix(previous.count) == previous)
        let complete = InkMask(coverage: coverage, width: width, height: height, continuing: mask, progress: 1)
        precondition(complete.stencil(at: 0) == previous)
        for t in [0.0, 0.42, 1.0] {
            let back = taller.withdrawal(at:t)
            precondition(back.stencil(at:1) == taller.stencil(at:t))
            let half = back.stencil(at:0.5)
            let first = back.stencil(at:1)
            precondition(half.indices.allSatisfy { half[$0] >= first[$0] })
            precondition(back.stencil(at:0).allSatisfy { $0 == 255 })
        }
    }

    static func testStreaming() throws {
        var stream = ReplyStream()
        for item in [": OPENROUTER PROCESSING", "", "event: completion",
                     #"data: {"choices":[{"delta":{"role":"assistant"}}]}"#,
                     #"data: {"choices":[{"delta":{"reasoning":"internal"}}]}"#] {
            let changed = try stream.receive(item)
            precondition(!changed && stream.text.isEmpty)
        }
        try stream.receive(#"data: {"choices":[{"delta":{"content":"Знак"}}]}"#)
        precondition(stream.text == "Знак" && !stream.finished)
        precondition((try? stream.result()) == nil)
        try stream.receive(#"data:{"choices":[{"delta":{"content":" моря 🌊"},"finish_reason":null}]}"#)
        try stream.receive(#"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#)
        try stream.receive(#"data: {"choices":[],"usage":{"total_tokens":6}}"#)
        let result = try stream.result()
        precondition(result == "Знак моря 🌊")
        try stream.receive("data: [DONE]")
        precondition(stream.finished)
        for message in ["data: {", #"data: {"error":{"code":502}}"#,
                        #"data: {"choices":[{"finish_reason":"error","delta":{}}]}"#,
                        #"data: {"choices":[{"finish_reason":"length"}]}"#] {
            var broken = ReplyStream()
            do { try broken.receive(message); fatalError() } catch CloudError.response {}
        }
        var empty = ReplyStream()
        try empty.receive("data: [DONE]")
        precondition((try? empty.result()) == nil)
    }

    static func testFamily() throws {
        let fm=FileManager.default
        let dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:dir)}
        let source=FamilySource(id:UUID(),folder:dir,format:"TXT")
        let bytes=Data("Семейная книга".utf8)
        try bytes.write(to:dir.appendingPathComponent("source.txt"))
        let privateNote="Private-456"
        try Data(privateNote.utf8).write(to:dir.appendingPathComponent("notes.json"))
        let entry=try source.describe("Роман")
        let json=String(decoding:try JSONEncoder().encode(entry),as:UTF8.self)
        precondition(entry.valid && !json.contains(privateNote) && !json.contains(source.id.uuidString))
        precondition(FamilySource.match([entry],in:[source])[entry.hash]==source.id)
        try Data("Новая редакция".utf8).write(to:dir.appendingPathComponent("source.txt"))
        precondition(FamilySource.match([entry],in:[source]).isEmpty)
        precondition(!FamilyEntry(hash:entry.hash,name:"../a.txt",size:9).valid)
        precondition(!FamilyEntry(hash:entry.hash,name:"notes.json",size:9).valid)
        precondition(!FamilyEntry(hash:entry.hash,name:"a.pdf",size:190_000_000).valid)
        let token=Data(repeating:1,count:32).base64EncodedString()
        let host=try FamilyHost("InkMind1|192.168.10.11|\(token)|\(token)")
        precondition(host.address=="192.168.10.11")
        precondition((try? FamilyHost("InkMind1|203.0.113.1|\(token)|\(token)"))==nil)
        // TXT values use unpadded Base64. Stored secrets retain their original format.
        let record=String(token.dropLast())
        let fields=["v":"2","ip":"192.168.10.42","pin":record]
        for bad in ["",String(record.dropLast()),record+"?",String(repeating:"!",count:43)] {
            precondition(NearbyLibrary(name:"test",fields:["v":"2","ip":host.address,"pin":bad])==nil)
        }
        guard let found=NearbyLibrary(name:"InkMind",fields:fields) else{fatalError()}
        let windowsTXT=["v":"2","ip":"192.168.10.2","pin":"//79/Pv6+fj39vX08/Lx8O/u7ezr6uno5+bl5OPi4eA"]
        precondition(NearbyLibrary(name:"InkMind-test",fields:windowsTXT)?.pin==Data((0..<32).map{UInt8(255-$0)}))
        let migrated=try found.known(host)
        let stored=try FamilyHost(migrated.saved)
        precondition(stored.address=="192.168.10.42" && stored.pin==host.pin && stored.token==host.token)
        let other=Data(repeating:2,count:32)
        let changed=NearbyLibrary(name:"InkMind",fields:["v":"2","ip":host.address,"pin":String(other.base64EncodedString().dropLast())])
        precondition(changed != nil && (try? changed!.known(host))==nil)
        for ip in ["127.0.0.1","172.32.0.1","192.168.1.1:99","10.001.2.3","203.0.113.1","::1","10.0.0.1.example.org"] {
            precondition(NearbyLibrary(name:"test",fields:["v":"2","ip":ip,"pin":record])==nil)
        }
        let check=PairCheck(pin:host.pin,salt:other)
        let digits=try check.digits(Data(repeating:3,count:32).base64EncodedString())
        precondition(check.commitment=="Y3zxW35hGSHPfpqbXpktjS1mgV8Qwv8NnyfSckvHm18=" && digits=="236981")
        precondition((try? check.digits("x"))==nil)
        print("Wi-Fi discovery records, address migration, and pairing vector passed")
        print("Family shelf privacy and matching passed")
    }

    static func testPageToolsAndLinks() throws {
        var table=PageElement(.table)
        table.cells[1]=["Ключ","Клетка","Значение"]
        table.addColumn()
        precondition(table.width==4 && table.cells[1][2]=="Значение")
        table.removeColumn(1)
        precondition(table.valid && table.cells[1][1]=="Значение")
        var tasks=PageElement(.tasks)
        tasks.cells=[["Купить"],["Найти"],["Прочитать"]]
        tasks.done=[0,2]
        tasks.removeRow(0)
        precondition(tasks.done==[1] && tasks.text.contains("☑  Прочитать"))
        var field=PageElement(.field)
        field.cells=[["Тема","История"]]
        let layout=PageLayout(margin:47,ruled:true,elements:[field,table,tasks])
        precondition(layout.valid && layout.emptyCopy.elements.isEmpty && layout.emptyCopy.margin==47)
        let pad=PadFile(title:"Тетрадь",pages:[PadPage(),PadPage(landscape:true,layout:layout)])
        let copy=try JSONDecoder().decode(PadFile.self,from:JSONEncoder().encode(pad))
        precondition(copy.pages[0].layout==nil && copy.pages[1].layout==layout && PadSync.valid(copy))
        precondition(copy.bodyText.contains("Значение") && copy.bodyText.contains("Тема — История"))
        table.cells.append([])
        precondition(!table.valid)
        let first=UUID(),second=UUID(),third=UUID()
        let input=[(first,TopicMatch.keys("Выбор и свободная воля")),
                   (first,TopicMatch.keys("Независимость и свобода")),
                   (second,TopicMatch.keys("Выбрать свою судьбу"))]
        var scope=IdeaScope(books:[first])
        precondition(scope.includes(first,.note) && !scope.includes(first,.reply) && !scope.includes(second,.excerpt))
        let within=IdeaPair.suggestions(Array(input.prefix(2)),scope:scope)
        precondition(within.count==1 && within[0].caption.contains("Свобода"))
        scope.books.insert(second)
        precondition(!scope.includes(third,.note))
        let across=IdeaPair.suggestions(input,scope:scope)
        precondition(across.count==1 && across[0].a==0 && across[0].b==2)
        scope.crossOnly=false
        precondition(IdeaPair.suggestions(input,scope:scope).count==2)
        let entry=DefinitionText(word:"Умный",meaning:"Умный — (прил.) способный рассуждать")
        precondition(entry.label=="прил." && entry.body=="способный рассуждать")
        let plain=DefinitionText(word:"Маяк",meaning:"Башня у моря",custom:"сущ.")
        precondition(plain.label=="сущ." && plain.body=="Башня у моря")
        print("Notebook layout round trip, cell edits, checks, one-book and multi-book matches, dictionary labels passed")
    }

    static func testStudio() throws {
        for (ext,word) in [("docx","Чернила"),("xlsx","Книга"),("pptx","Слайд")] {
            let bytes=try Data(contentsOf:URL(fileURLWithPath:"build/fixtures/Test."+ext))
            let book=try OfficeFiles.decode(bytes,type:ext)
            precondition(book.sections.joined().contains(word))
            if ext=="xlsx" {precondition(book.sections.joined().contains("126"))}
        }
        let points=(0...90).map { i -> CGPoint in
            let a=CGFloat(i)*CGFloat.pi/45
            return CGPoint(x:60+40*cos(a),y:60+38*sin(a))
        }
        precondition(SnapShape.refine(points)?.count == 97)
        var motion=HangingMotion(angle:0.6,speed:1)
        for _ in 0..<420 { motion.tick(1.0/30,length:119) }
        precondition(!motion.awake)
        let view=CGSize(width:1024,height:768)
        precondition(WallSpace.clamp(0)==0.1 && WallSpace.clamp(4)==3.2)
        precondition(WallSpace.pan(-9999,dimension:1000,zoom:1)==(-4500))
        precondition(abs(WallSpace.pan(9999,dimension:1000,zoom:0.1)-450)<0.001)
        precondition(WallSpace.position(-3.2)==(-3.2) && WallSpace.position(9)==5.2)
        let fit=WallSpace.fit(CGRect(x:-1024,y:0,width:4096,height:768),in:view)
        precondition(abs(fit-0.23)<0.0001)
        let sticker=WallObject(caption:"Улика",kind:"Стикер",stickerColor:4,x:-1.6,y:2.5)
        let savedSticker=try JSONDecoder().decode(WallObject.self,from:JSONEncoder().encode(sticker))
        precondition(savedSticker.stickerColor==4 && savedSticker.x==(-1.6) && savedSticker.y==2.5)
        let roman=PagePreset(name:"Роман",face:"Georgia",size:22,spacing:2,margin:52,spread:true)
        var personal=roman
        personal.name="Тихий вечер";personal.paper="Кремовая";personal.ink="Сепия"
        personal.shade=0.25;personal.warmth=0.5
        let savedStyles=try JSONDecoder().decode([PagePreset].self,from:JSONEncoder().encode([personal]))
        precondition(savedStyles==[personal] && PagePreset.index("тихий вечер",in:savedStyles)==0)
        precondition(roman.matches(personal) && !personal.matches(roman))
        personal.size=23
        precondition(!roman.matches(personal))
        precondition(PagePreset.gap(size:20,ratio:1.2,natural:23.1)==1)
        precondition(PagePreset.gap(size:20,ratio:1.2,natural:28)==0)
        var scene=Investigation()
        let x=WallObject(caption:"A"),y=WallObject(caption:"B")
        scene.items=[x,y];scene.threads=[ThreadLink(from:x.id,to:y.id)]
        scene.remove(x.id);precondition(scene.threads.isEmpty && scene.items.count==1)
        let pad=PadFile(title:"Тетрадь",pages:[PadPage(style:.week,text:"Задача")],section:3,anchor:42)
        precondition(pad.follows(PageAddress(section:3,range:NSRange(location:32,length:15),length:100),pdf:false))
        precondition(WritingAlphabet.repair("Pуccкий тeкcт, USB и 2026.",language:"ru")=="Русский текст, USB и 2026.")
        precondition(WritingAlphabet.repair("bооk, Ёж",language:"en")=="book, Ёж")
        precondition(WritingAlphabet.repair("Книга OpenAI",language:nil)=="Книга OpenAI")
        let glyphBoxes = [CGRect(x:9,y:30,width:8,height:14),CGRect(x:0,y:31,width:8,height:14),
                          CGRect(x:0,y:5,width:36,height:15),CGRect(x:31,y:30,width:25,height:14)]
        precondition(WritingAlphabet.join(["а","Д","потом","или"],boxes:glyphBoxes)=="Да или\nпотом")
        var bound = pad
        bound.id=UUID();bound.group="  Учёба ";bound.priority=2;bound.title="Альбом"
        bound.coverFinish=2;bound.coverSeal="leaf";bound.elastic=false
        let roundTrip=try JSONDecoder().decode(PadFile.self,from:JSONEncoder().encode(bound))
        precondition(roundTrip.coverFinish==2 && roundTrip.coverSeal=="leaf" && roundTrip.elastic==false)
        let decoded=try JSONDecoder().decode(PadFile.self,from:JSONEncoder().encode(pad))
        precondition(decoded.coverFinish==nil && decoded.elastic==nil && decoded.grade==0 && decoded.groupName.isEmpty)
        precondition(roundTrip.groupName=="Учёба" && roundTrip.grade==2)
        precondition(PadOrder.priority.ordered([decoded,roundTrip]).first?.id==roundTrip.id)
        precondition(PadOrder.group.ordered([roundTrip,decoded]).first?.id==decoded.id)
        precondition(PadOrder.title.ordered([decoded,roundTrip]).first?.id==roundTrip.id)
        precondition(decoded.bodyText=="Задача" && PadSync.valid(decoded))
        precondition(PadSync.choose("a","b","c") == .conflict)
        precondition(PadSync.choose("a","b","a") == .download)
        precondition(PadSync.choose("a","b","b") == .upload)
        let fm=FileManager.default
        let dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source=dir.appendingPathComponent("test")
        try fm.createDirectory(at:source,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:dir)}
        let data=Data(repeating:32,count:1100000)
        try data.write(to:source.appendingPathComponent("item"))
        let inside=source.appendingPathComponent("Тетрадь 1")
        try fm.createDirectory(at:inside,withIntermediateDirectories:true)
        try Data().write(to:inside.appendingPathComponent("empty.txt"))
        let archive=dir.appendingPathComponent("backup")
        let code=InkBackup.generate()
        try InkBackup.seal(root:source,into:archive,code:code)
        let target=dir.appendingPathComponent("restored")
        try InkBackup.unpack(archive,into:target,code:code)
        let restored=try Data(contentsOf:target.appendingPathComponent("item"))
        precondition(data==restored)
        precondition(fm.fileExists(atPath:target.appendingPathComponent("Тетрадь 1/empty.txt").path))
        do {try InkBackup.unpack(archive,into:dir.appendingPathComponent("invalid"),code:InkBackup.generate());preconditionFailure()}catch{}
        print("Studio tests passed")
    }

    static func testHandwriting() throws {
        let emptyNote=PenContext(nearby:"фраза из книги")
        precondition(PenContext.sdkPrefix(emptyNote.prefix)==" ")
        precondition(PenContext.sdkPrefix(PenContext(preceding:"слово",useLines:false).prefix)==" ")
        precondition(PenContext.sdkPrefix(PenContext(preceding:"слово").prefix)=="слово ")
        precondition(PenContext.sdkPrefix("\u{0}")==" ")
        let changes=[PenCorrection(from:"гсссе",to:"Гессе"),PenCorrection(from:"карта",to:"план"),
                     PenCorrection(from:"план",to:"замысел"),PenCorrection(from:"карта мира",to:"атлас")]
        let data=try JSONEncoder().encode(changes)
        let saved=try JSONDecoder().decode([PenCorrection].self,from:data)
        precondition(changes==saved)
        let table=PenDictionary(saved)
        precondition(table.apply("Гсссе, карта мира! Карта.")=="Гессе, атлас! План.")
        precondition(table.apply("КАРТА, карта-план, картами, карта2")=="ПЛАН, карта-план, картами, карта2")
        precondition(PenDictionary([]).apply("карта")=="карта")
        let proposed=PenCorrection.change("Это слово «гсссе»!","Это слово «Гессе»!")
        precondition(proposed?.from=="гсссе" && proposed?.to=="Гессе")
        precondition(PenCorrection.change("без правок","без правок")==nil)
        let context=PenContext(preceding:"Утром мы вышли за ворота",nearby:"Ветер над морем")
        precondition(context.prefix.count==20 && context.prefix.hasSuffix("ворота "))
        precondition(PenContext(useLines:false).continuing("test",with:"text")=="")
        precondition(context.continuing("Море ",with:"было спокойным").hasSuffix("было спокойным "))
        precondition(context.suggestedLanguage=="ru" && PenContext(nearby:"At sea").suggestedLanguage=="en")
        let result=context.ranked(["Вечер","Ветер","Ветер"],dictionary:table)
        precondition(result==["Ветер","Вечер"])
        precondition(context.ranked(["гсссе"],dictionary:table)==["Гессе","гсссе"])
        let rows=PenLines.groups([CGRect(x:5,y:41,width:14,height:12),CGRect(x:5,y:2,width:11,height:12),
                                  CGRect(x:7,y:0,width:1,height:1),CGRect(x:17,y:4,width:18,height:10)])
        precondition(rows==[[1,2,3],[0]])
        precondition(PenTranscripts.combine([["A","a"],["B","b"]])==["A\nB","a\nB","A\nb"])
        let page=PagePreset(name:"Одна",face:"Georgia",size:22,spacing:4,margin:44,spread:false,paper:"Бумага")
        var facing=page;facing.spread=true
        precondition(!page.matches(facing))
        let legacyData=try JSONEncoder().encode(page)
        let previous=try JSONDecoder().decode(PagePreset.self,from:legacyData)
        var spaced=page;spaced.tracking=0
        precondition(previous.matches(spaced))
        spaced.tracking=0.6
        let restored=try JSONDecoder().decode(PagePreset.self,from:JSONEncoder().encode(spaced))
        precondition(restored.matches(spaced) && !previous.matches(spaced))
        print("Digital Ink line order, context, correction dictionary and page layout tests passed")
    }

    @MainActor static func main() async throws {
        setbuf(stdout,nil)
        if CommandLine.arguments.contains("--model-download") {
            do { try await testModelDownload() }
            catch { print("Direct model transfer failed",error.localizedDescription); exit(1) }
            return
        }
        try testClassics()
        try testOPDS()
        try await testOPDSChannel()
        try testCommunity()
        try testPictureLines()
        print("Checking first word in an empty note")
        try await testInference()
        try testHandwriting()
        try testReflow()
        try testStudio()
        try testFamily()
        try testActivity()
        try testPageToolsAndLinks()
        try testReading()
        benchmark()
        testInk()
        try testStreaming()
        var multi=BookText()
        let italicText=String(repeating:"А",count:8020)
        try multi.append(italicText,layout:[FlowSpan(start:7990,length:30,level:0,centered:false,italic:true)])
        precondition(multi.media.flow?[0]?.first?.length==10 && multi.media.flow?[1]?.first?.length==20)
        let flowData=try Data(contentsOf:URL(fileURLWithPath:"build/fixtures/Footnotes.epub"))
        let flow=try BookText.decode(flowData,type:"epub")
        let archived=try JSONEncoder().encode(flow.media)
        let flowMedia=try JSONDecoder().decode(BookMedia.self,from:archived)
        precondition(flow.sections.count>=2 && flowMedia.headings==["Глава 4","4.1 Маяк"])
        var values=[String](), refs=[String]()
        for (i,s) in flow.sections.enumerated(){
            precondition(!s.contains("комментарий"))
            for span in flowMedia.flow?[i] ?? [] {
                precondition(span.fits(s.utf16.count))
                if span.italic==true {
                    precondition((s as NSString).substring(with:span.range)=="ветер")
                }
                values.append((s as NSString).substring(with:span.range))
                if let note=span.note {refs.append(note)} else if span.italic != true {precondition(span.centered)}
            }
        }
        precondition(values==["Глава 4","ветер","1","4.1 Маяк","1"])
        precondition(refs==["1. Первый комментарий.","1. Второй комментарий."])
        print("EPUB heading levels, UTF-16 ranges, repeated labels and footnote split passed")
        for ext in ["epub", "fb2"] {
            let url = URL(fileURLWithPath: "build/fixtures/Test." + ext)
            let data = try Data(contentsOf: url)
            let book = try BookText.decode(data, type: ext)
            precondition(book.title == (ext == "epub" ? "Морской ветер" : "Звёздный порт"))
            precondition(book.genre == (ext == "epub" ? "Приключения" : "Фэнтези"))
            precondition(book.author == (ext == "epub" ? "Иван Синицын" : "Ирина Белова"))
            precondition(book.sections[0].contains("Старая астролябия блестела"))
            precondition(!book.sections[0].contains("Скрытый"))
            precondition(book.sections.last!.hasSuffix("курс."))
            precondition((try? BookText.decode(Data(data.prefix(20)), type: ext)) == nil)
        }
        let story = """
        <FictionBook xmlns:l="http://www.w3.org/1999/xlink"><body><section>
        <title><p>Маяк</p></title><image l:href="#sea"/>
        <table><tr><th>Год</th><th>Название</th></tr><tr><td>1850</td><td>Ветер</td></tr></table>
        </section></body><binary id="sea" content-type="image/png">AAEC</binary></FictionBook>
        """
        let media = try BookText.decode(Data(story.utf8), type: "fb2")
        precondition(media.media.headings == ["Маяк"])
        precondition(media.media.tables.first?.last == ["1850", "Ветер"])
        precondition(media.images[1] == Data([0,1,2]))
        precondition(media.sections[0].contains("⟦Иллюстрация 1⟧"))
        let field = [[CGPoint(x: 0, y: 50), CGPoint(x: 150, y: 53)],
                     [CGPoint(x: 4, y: 100), CGPoint(x: 151, y: 102)],
                     [CGPoint(x: 50, y: 0), CGPoint(x: 48, y: 150)],
                     [CGPoint(x: 100, y: 0), CGPoint(x: 101, y: 150)]]
        precondition(GridRules.board(field) != nil)
        precondition(GridRules.board(Array(repeating: field[0], count: 4)) == nil)
        let doubleWin = [1,-1,1,-1,1,-1,1,-1,1]
        precondition(GridRules.wins(doubleWin, 1).count == 2)
        precondition(GridRules.move(doubleWin, -1) == nil)
        precondition(GridRules.move([1,1,0,0,-1,0,0,0,0], -1) == 2)
        let centers = [CGPoint(x: 15,y: 15), CGPoint(x: 55,y: 55), CGPoint(x: 95,y: 95)]
        precondition(GridRules.crossed([CGPoint(x: 100,y: 103), .zero], centers: centers, radius: 8))
        precondition(!GridRules.crossed([.zero, centers[1]], centers: centers, radius: 8))
        let garbage = Data(repeating: 255, count: 65560)
        precondition((try? EPUBArchive(garbage)) == nil)
        let entity = Data("<!DOCTYPE x [<!ENTITY x 'test'>]><body>&x;</body>".utf8)
        precondition((try? BookText.decode(entity, type: "fb2")) == nil)
        let long = try BookText.decode(Data(String(repeating: "к", count: 19000).utf8), type: "txt")
        precondition(long.sections.count == 3 && long.sections.joined().count == 19000)

        let text = "Старая астролябия блестела. Секрет"
        let source = text as NSString
        let words = InkSelection.words(in: text, range: NSRange(location: 0, length: source.length)) { range in
            CGRect(x: CGFloat(range.location * 10), y: 30, width: CGFloat(range.length * 10), height: 22)
        }
        precondition(words.count == 4)
        let loop = [CGPoint(x: 67, y: 22), CGPoint(x: 174, y: 22), CGPoint(x: 174, y: 61),
                    CGPoint(x: 67, y: 61), CGPoint(x: 67, y: 22)]
        let result = try InkSelection.select(path: loop, words: words, text: text)
        precondition(result.text == "астролябия" && result.action == .explain)
        precondition(result.context == "Старая ")
        let tap = try InkSelection.select(path: [CGPoint(x: 89, y: 44)], words: words, text: text)
        precondition(tap.text == result.text)
        let line = try InkSelection.select(path: [CGPoint(x: 267, y: 55), CGPoint(x: 8, y: 54)], words: words, text: text)
        precondition(line.text == "Старая астролябия блестела" && line.action == .simplify)
        precondition((try? InkSelection.select(path: [.zero], words: words, text: text)) == nil)
        let order = Rotation.order(.gemini, enabled: true)
        precondition(order == [.gemini, .router, .groq])
        precondition(Rotation.order(.router, enabled: false) == [.router])
        precondition(!Provider.router.valid("paid"))
        let candidates = order.map {
            Inquiry(provider: $0, model: $0.defaultModel, passage: result, question: "Значение", previous: "", detailed: false)
        }
        precondition(Set(candidates.map(\.key)).count == 3)
        let standalonePassage = Passage(range:result.range,text:"Термин",context:"PRIVATE-CONTEXT",action:.meaning)
        var isolated = Inquiry(provider:.router,model:Provider.router.defaultModel,passage:standalonePassage,
                               question:ReadingAction.meaning.prompt,previous:"PRIVATE-HISTORY",detailed:false,standalone:true)
        let dictionary = try isolated.request(token:"mock")
        let contents = String(decoding:dictionary.httpBody ?? Data(),as:UTF8.self)
        precondition(contents.contains("Термин") && !contents.contains("PRIVATE-"))
        let isolatedKey=isolated.key
        isolated.standalone=false
        let withContext = try isolated.request(token:"mock")
        precondition(isolated.key != isolatedKey && String(decoding:withContext.httpBody ?? Data(),as:UTF8.self).contains("PRIVATE-CONTEXT"))
        for inquiry in candidates {
            let req = try inquiry.request(token: "mock")
            precondition(req.url?.scheme == "https" && req.httpMethod == "POST")
            precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer mock")
            let payload = String(decoding: req.httpBody!, as: UTF8.self)
            precondition(!payload.contains("Секрет") && !payload.contains("mock"))
            let body = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String:Any]
            precondition(body["stream"] as? Bool == true)
            if inquiry.provider == .router {
                precondition((body["provider"] as? [String:String])?["sort"] == "latency")
            } else { precondition(body["provider"] == nil) }
        }
        let answer = Data(#"{"choices":[{"message":{"content":"Значение"}}]}"#.utf8)
        let parsed = try Inquiry.parse(answer, status: 200)
        precondition(parsed == "Значение")
        do { _ = try Inquiry.parse(Data(), status: 429); fatalError() }
        catch CloudError.busy { }
        let suite = "InkMindTest." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var called: [Provider] = []
        let (used, _) = try await Rotation.run(candidates, defaults: defaults, key: { _ in "mock" }) { request, _ in
            called.append(request.provider)
            if request.provider == .gemini { throw CloudError.busy(90) }
            return "OK"
        }
        precondition(used.provider == .router && called == [.gemini, .router])
        called = []
        do {
            _ = try await Rotation.run(candidates, defaults: defaults, key: { _ in "mock" }) { request, _ in
                called.append(request.provider)
                throw CloudError.key
            }
            fatalError()
        } catch CloudError.key {}
        precondition(called == [.router])
        called = []
        do {
            _ = try await Rotation.run(candidates, defaults: defaults, key: { _ in "mock" }) { request, _ in
                called.append(request.provider)
                throw CloudError.offline
            }
            fatalError()
        } catch CloudError.offline {}
        precondition(called == [.router])
        called = []
        do {
            _ = try await Rotation.run(candidates, defaults: defaults, key: { $0 == .router ? nil : "mock" }) { request, _ in
                called.append(request.provider)
                throw CloudError.busy(30)
            }
            fatalError()
        } catch CloudError.busy {}
        precondition(called == [.groq])
        print("InkMind core tests passed")
    }
}
