import Foundation

// Intercept every request in this session, including failures. No live catalogue or global registration.
private final class OPDSFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let scenario = url.lastPathComponent
        var headers = ["Content-Type":"application/octet-stream"]
        if scenario != "unknown" && scenario != "empty" {
            headers["Content-Length"] = scenario == "oversized" ? "9" : "8"
        }
        let response = HTTPURLResponse(url:url,statusCode:scenario == "busy" ? 503 : 200,
                                       httpVersion:"HTTP/1.1",headerFields:headers)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        if scenario == "empty" {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        client?.urlProtocol(self,didLoad:Data([0,1,2]))
        if scenario == "waiting" { return } // The test cancels after the first write.
        if scenario == "lost" {
            client?.urlProtocol(self,didFailWithError:URLError(.networkConnectionLost))
            return
        }
        if scenario != "short" && scenario != "oversized" {
            client?.urlProtocol(self,didLoad:Data([3,4,5,6,7]))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class OPDSProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events = [OPDSProgress]()
    func record(_ event: OPDSProgress) {
        lock.lock()
        defer { lock.unlock() }
        events.append(event)
    }

    func check(knownSize: Bool) {
        lock.lock()
        defer { lock.unlock() }
        precondition(events.last?.received == 8 && events.last?.total == 8 && events.last?.fraction == 1)
        precondition(events.allSatisfy { $0.speed.isFinite && $0.speed >= 0 })
        precondition(zip(events,events.dropFirst()).allSatisfy { $0.0.received <= $0.1.received })
        if knownSize {
            for event in events where event.received > 0 {
                precondition(event.total == 8 && event.fraction == Double(event.received) / 8)
            }
        } else {
            precondition(events.dropLast().contains { $0.received > 0 && $0.total == nil && $0.fraction == nil })
        }
    }
}

extension CoreTests {
    static func testOPDSChannel() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OPDSFixtureProtocol.self]
        let channel = OPDSChannel(connections:2,timeout:5,configuration:configuration)
        defer { channel.invalidate() }
        let disk = FileManager.default
        let folder = disk.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try disk.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? disk.removeItem(at:folder) }
        func request(_ scenario: String) -> URLRequest {
            URLRequest(url:Flibusta.base.appendingPathComponent("b/42/" + scenario),timeoutInterval:5)
        }

        let expected = Data([0,1,2,3,4,5,6,7])
        for scenario in ["known","unknown"] {
            let log = OPDSProgressLog()
            let file = folder.appendingPathComponent(scenario)
            let data = try await channel.load(request(scenario),limit:8,to:file) { log.record($0) }
            let stored = try Data(contentsOf:file)
            precondition(data == expected && stored == expected)
            log.check(knownSize:scenario == "known")
        }

        // A declared size can exceed the limit before the body does, or be absent altogether.
        for scenario in ["oversized","unknown"] {
            do {
                _ = try await channel.load(request(scenario),limit:7)
                preconditionFailure("Accepted an oversized OPDS response: " + scenario)
            } catch OPDSFailure.tooLarge {}
        }
        for scenario in ["busy","short","lost","empty"] {
            let file = folder.appendingPathComponent(scenario)
            do {
                _ = try await channel.load(request(scenario),limit:8,to:file)
                preconditionFailure("Accepted a failed OPDS response: " + scenario)
            } catch {
                precondition(!disk.fileExists(atPath:file.path))
            }
        }

        // Cancel before starting to avoid relying on network delays or test runner scheduling.
        let pending = request("known")
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await channel.load(pending,limit:8)
        }
        do {
            _ = try await cancelled.value
            preconditionFailure("Cancelled OPDS request returned data")
        } catch is CancellationError {} catch let error as URLError where error.code == .cancelled {}
        let stalled = request("waiting")
        let partial = folder.appendingPathComponent("cancelled.part")
        let (events, signal) = AsyncStream<Int64>.makeStream()
        let active = Task {
            defer { signal.finish() }
            return try await channel.load(stalled,limit:8,to:partial) { update in
                signal.yield(update.received)
            }
        }
        for await received in events where received > 0 {
            precondition(received == 3 && disk.fileExists(atPath:partial.path))
            active.cancel()
            break
        }
        do {
            _ = try await active.value
            preconditionFailure("An interrupted OPDS download returned a file")
        } catch is CancellationError {} catch let error as URLError where error.code == .cancelled {}
        precondition(active.isCancelled && !disk.fileExists(atPath:partial.path))
        let memory = try await channel.load(pending,limit:8)
        precondition(memory == expected)
        precondition(OPDSResponseError.canRetry(URLError(.networkConnectionLost)))
        precondition(OPDSResponseError.canRetry(OPDSResponseError.status(503)))
        precondition(!OPDSResponseError.canRetry(OPDSResponseError.status(403)))
        precondition(!OPDSResponseError.canRetry(OPDSFailure.tooLarge))
        precondition(!OPDSResponseError.canRetry(CancellationError()))
        let cache = OPDSPageCache()
        let search = Flibusta.search("Белый снег",scope:.books)!
        let same = Flibusta.search(" БЕЛЫЙ   снег ",scope:.books)!
        let author = Flibusta.search("Белый снег",scope:.authors)!
        var result = OPDSPage()
        result.authors = [OPDSAuthor(id:"23",name:"Автор",count:"1")]
        await cache.put(result,for:search,now:1)
        await cache.put(result,for:Flibusta.newBooks,now:1)
        let matches = await cache.suggestions("Авт",scope:.authors,now:100)
        precondition(matches.authors.map(\.id) == ["23"] && matches.books.isEmpty)
        let hit = await cache.get(same,now:100)
        let miss = await cache.get(author,now:100)
        let stale = await cache.get(Flibusta.newBooks,now:100)
        let expired = await cache.get(same,now:242)
        precondition(hit?.authors.first?.id == "23" && miss == nil && stale == nil && expired == nil)
        let snapshotsDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:snapshotsDir) }
        let shelfDisk = FlibustaSnapshots(directory:snapshotsDir)
        let sample = OPDSBook(id:"12",title:"Волны",author:"Автор",genre:"",year:"",language:"ru",
                              blurb:"",cover:nil,links:[.epub:Flibusta.base.appendingPathComponent("b/12/epub")])
        let first = OPDSPage(books:[sample])
        await shelfDisk.remember(first,for:search)
        await shelfDisk.remember(first,for:Flibusta.newBooks)
        await shelfDisk.remember(sample)
        let again = FlibustaSnapshots(directory:snapshotsDir)
        let shelf = await again.snapshot(Flibusta.newBooks)
        let card = await again.edition("12")
        let privateSearch = await again.snapshot(search)
        let diskFiles = try FileManager.default.contentsOfDirectory(atPath:snapshotsDir.path)
        precondition(shelf?.books.first?.title == "Волны" && card?.directFile(.epub) == sample.directFile(.epub))
        precondition(privateSearch == nil && diskFiles.count == 2)
        try FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-86_410)],ofItemAtPath:snapshotsDir.appendingPathComponent("arrivals.json").path)
        let staleShelf = await again.snapshot(Flibusta.newBooks)
        precondition(staleShelf == nil)
        let file = snapshotsDir.appendingPathComponent("edition-12.json")
        try Data([1,2,3]).write(to:file)
        let broken = await again.edition("12")
        precondition(broken == nil)
        print("Direct catalogue snapshots, matching, expiry and corrupt cache handling passed")
        print("Offline file transfers, progress, size limits, HTTP errors, truncation and cancellation passed")
    }

    static func testOPDS() throws {
        guard let url = Flibusta.search("  Ёж   & +  ",scope:.books) else { preconditionFailure() }
        let params = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems
        precondition(params?.first?.value == "еж & +" && params?.count == 2)
        precondition(!url.absoluteString.contains("+"))
        precondition(Flibusta.search(" ",scope:.authors) == nil)
        precondition(Flibusta.search("Белова",scope:.authors)?.query?.contains("cha=on") == true)
        for link in ["http://flibusta.is/b/1/download","https://flibusta.is.evil.example/b/2/download",
                     "//other.example/opds/search","file:///tmp/x","https://user@flibusta.is/b/1",
                     "https://flibusta.is:123/b/5","/admin"] {
            precondition(Flibusta.link(link,in:url) == nil)
        }
        precondition(Flibusta.link("https://static.flibusta.is:443/converter/get/convert?out=epub",in:url) != nil)
        precondition(Flibusta.link("https://static.flibusta.is/b.fb2/title.fb2.zip",in:url) != nil)
        let author = OPDSAuthor(id:"31",name:"Ирина Белова",count:"2 книги")
        precondition(author.books.path == "/a/31" && author.books.query == "order=a")
        precondition(Flibusta.link("/opds/search",in:url) == nil)
        precondition(Flibusta.link("/b/42/epub/opds",in:url) == nil)
        precondition(Flibusta.link("/b/42/epub",in:url)?.path == "/b/42/epub")
        let old = OPDSBook(id:"42",title:"Звёздный порт",author:"Ирина Белова",genre:"",year:"",language:"ru",
            blurb:"",cover:Flibusta.link("/i/42/cover.jpg",in:url),
            links:[.fb2:Flibusta.base.appendingPathComponent("b/42/fb2/opds"),
                   .epub:Flibusta.base.appendingPathComponent("b/91/epub")],
            seriesURL:Flibusta.base.appendingPathComponent("opds/sequencebooks/8"))
        let restored = try JSONDecoder().decode(OPDSBook.self,from:JSONEncoder().encode(old)).directEdition
        precondition(restored.id == old.id && restored.title == old.title && restored.cover == old.cover)
        precondition(restored.needsDetails && restored.links.isEmpty && restored.seriesURL == nil)
        precondition(old.directFile(.epub) == nil && old.directFile(.fb2) == nil)
        var page = OPDSPage()
        page.books = [restored]
        page.authors = [author]
        var merged = OPDSPage()
        merged.append(page)
        merged.append(page)
        precondition(merged.books.count == 1 && merged.authors.count == 1)
        try testEditionArt(restored)
        try testWebSearch()
        try testWebLists()
        try testOPDSBrowsing()

        func fixture(_ name: String) throws -> Data {
            try Data(contentsOf:URL(fileURLWithPath:"build/fixtures/"+name))
        }
        let epub = try OPDSFormat.epub.document(fixture("Test.epub"))
        let parsed = try BookText.decode(epub,type:"epub")
        precondition(!parsed.sections.isEmpty)
        let fb = try OPDSFormat.fb2.document(fixture("Catalog.fb2.zip"))
        let fbText = try BookText.decode(fb,type:"fb2")
        precondition(fbText.title == "Звёздный порт")
        let txt = try OPDSFormat.txt.document(fixture("Catalog.txt.zip"))
        precondition(String(decoding:txt,as:UTF8.self) == "Рассказ")
        precondition((try? OPDSFormat.epub.document(fb)) == nil)
        for format in OPDSFormat.allCases {
            precondition((try? format.document(Data("<html>error</html>".utf8))) == nil)
        }
        print("Direct catalog, legacy favorites, book cards, format selection, archive extraction and import passed")
    }

    private static func testEditionArt(_ item:OPDSBook) throws {
        precondition(item.illustrations == .unknown)
        func info(_ title:String, _ blurb:String = "") -> EditionIllustrations {
            EditionIllustrations.catalog(title:title,blurb:blurb,formats:[.epub,.fb2])
        }
        precondition(info("Остров [с цв. иллюстрациями]") == .listed)
        precondition(info("Остров","Издание с рисунками автора.") == .listed)
        precondition(info("Восток","Иллюстратор — И. Белов") == .listed)
        precondition(info("Восток","В книге 42 цветных иллюстрации.") == .listed)
        precondition(info("Ночь [без иллюстраций]","С иллюстрациями автора") == .absent)
        precondition(info("Мост","Иллюстрации отсутствуют.") == .absent)
        precondition(info("Мост","Она вспомнила о книге без иллюстраций.") == .unknown)
        precondition(info("Мост","Она любила книги с картинками.") == .unknown)
        precondition(info("Мост","Художник обложки — В. Иванов.") == .unknown)
        precondition(info("Мост","Иллюстрации не указаны.") == .unknown)
        precondition(EditionIllustrations.catalog(title:"С рисунками",blurb:"",formats:[.txt]) == .textOnly)

        func inspect(_ html:String) -> EditionIllustrations {
            var probe = IllustrationProbe(item)
            for byte in html.utf8 {
                if let result = probe.read(byte) { return result }
            }
            return .inconclusive
        }
        let header = #"<img src="/i/42/42/front.jpg"><h3 class=book>Глава 1</h3>"#
        let art = #"<center><img border=0 style='spacing 9px;' src="/i/42/42/i_001.png"></center>"#
        precondition(inspect(header + art) == .inPreview)
        precondition(inspect(#"<p class="book"><IMG SRC='/ib/42/42/023.JPg?v=1'>"#) == .inPreview)
        precondition(inspect(header + #"<img src="/i/42/42/cover.jpg"><img src="/img/znak.gif">"#) == .inconclusive)
        precondition(inspect(header + #"<img src="/i/42/142/pic.jpg"><img src="https://elsewhere.org/i/42/42/pic.jpg">"#) == .inconclusive)
        precondition(inspect(header + #"<img data-src="/i/42/42/pic.jpg">"#) == .inconclusive)
        precondition(inspect(art + header + "</body>" + art) == .inconclusive)
        precondition(inspect(header + String(repeating:"A",count:IllustrationProbe.limit) + art) == .inconclusive)
        let otherCover = OPDSBook(id:"42",title:"Пример",author:"",genre:"",year:"",language:"",blurb:"",
            cover:URL(string:"https://flibusta.is/ib/42/42/i_001.png"),links:[:])
        var probe = IllustrationProbe(otherCover)
        for byte in (header + art).utf8 { precondition(probe.read(byte) == nil) }
        print("Verified illustration hints, online fragment, cover exclusion and byte limit")
    }

    private static func testOPDSBrowsing() throws {
        let index = """
        <h3>Проза</h3><ul><li> <a name="prose"><a href="/g/prose">Роман</a> (prose) - 234
        </ul><h3>Поэзия</h3><li> <a href="/g/verse">Лирика</a> (verse) - 29
        """
        let fallback = try CatalogDates.genres(index)
        precondition(fallback.sections.map(\.title) == ["Проза","Поэзия"])
        var merged = OPDSPage()
        merged.append(fallback)
        merged.append(fallback)
        precondition(merged.sections.count == 2 && Flibusta.genres.path == "/g")
        let group = URLComponents(url:merged.sections[0].url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value
        precondition(group == "Проза")
        let genres = try CatalogDates.genres(index,group:group)
        precondition(genres.sections.count == 1 && genres.sections[0].count == "234")
        let books = """
        <h1 class="title">Роман</h1><h4>29.02.2024</h4>
        <h5><a href="/a/41">Ирина Белова</a></h5><a href="/b/52">Север [с иллюстрациями]</a><br>
        <a href="/b/53">Юг</a><br><div class="item-list"><a href="/g/prose?page=1">2</a>
        """
        let list = try CatalogDates.books(books,from:genres.sections[0].url)
        precondition(list.books.count == 2 && list.books[1].author == "Ирина Белова")
        precondition(list.books[0].illustrations == .listed && list.books[1].illustrations == .unknown && list.books[1].needsDetails)
        precondition(list.books[0].addedDay == "2024-02-29" && list.next?.query == "page=1")
        let wrongPager = try CatalogDates.books(books.replacingOccurrences(of:"/g/prose?",with:"/g/verse?"),from:genres.sections[0].url)
        precondition(wrongPager.next == nil)
        let details = """
        <script>var bookId = 52</script><a href="/a/41">Ирина Белова</a>
        <a href="/b/52/fb2">(fb2)</a><a href="/b/52/epub">(epub)</a>
        <a href="/b/53/pdf">(pdf)</a><a href="https://example.org/b/52/docx">(docx)</a>
        издание 1991 г. <a href="/s/8">Мир</a> Добавлена: 29.02.2024 <img src="/i/52/52/img.jpg" alt="Cover image"/>
        <h2>Аннотация</h2><p>Книга о море.</p><hr/><p>Текст отзыва</p>
        """
        let full = try CatalogDates.details(details,for:list.books[0])
        precondition(!full.needsDetails && full.year == "1991" && full.formats == [.epub,.fb2])
        precondition(full.cover?.path == "/i/52/52/img.jpg" && full.blurb == "Книга о море.")
        precondition((try? CatalogDates.details(details,for:list.books[1])) == nil)
        let saved = try JSONDecoder().decode(OPDSBook.self,from:JSONEncoder().encode(full))
        precondition(saved.links == full.links && saved.id == full.id)
        precondition(saved.directFile(.epub)?.path == "/b/52/epub" && saved.directFile(.fb2)?.path == "/b/52/fb2")
        precondition(saved.seriesURL?.path == "/s/8" && !saved.directEdition.needsDetails)
        precondition(CatalogDates.day("31.02.2025") == nil)
        precondition(CatalogDates.day("03.01.2026") == "2026-01-03")
    }
}

extension CoreTests {
    static func testWebSearch() throws {
        let query = "Дом + Сад"
        let bookURL = Flibusta.search(query,scope:.books)!
        let authorURL = Flibusta.search(query,scope:.authors)!
        precondition(bookURL.path == "/booksearch" && bookURL != authorURL)
        let books = """
        <h3>Найденные серии (1 - 1 из 1):</h3><ul><li><a href="/b/39">Серия</a></li></ul>
        <div class="item-list"><ul class="pager"><li class="pager-next last"><a href="https://invalid.invalid/">Далее</a></li></ul></div>
        <h3 style="margin-top: 10px;"> Найденные книги (1 - 2 из 4):</h3>
        <ul><li><a href="/b/41"><b>Дом</b>ик &amp; сад</a> - <a href="/a/17">О. Садов</a>, <a href="/a/9">А. Мир</a></li>
        <li><a href="/b/42"><span style="color: red">Дом</span>а</a></li>
        <li><a href="/b/41">Повтор</a></li>
        <li><a href="https://invalid.invalid/b/44">Чужая ссылка</a></li></ul>
        <div id="sidebar-right"><ul><li><a href="/b/47">В боковой панели</a></li></ul></div>
        """
        let page = try CatalogDates.webSearch(books,from:bookURL)
        precondition(page.books.map(\.id) == ["41","42"] && page.authors.isEmpty)
        precondition(page.books.map(\.title) == ["Домик & сад","Дома"] && page.books[0].author == "О. Садов, А. Мир")
        precondition(page.books.allSatisfy { $0.needsDetails && $0.links.isEmpty })
        let next = page.next!
        precondition(next.absoluteString == bookURL.absoluteString + "&page=1")
        let second = try CatalogDates.webSearch(books,from:next)
        precondition(second.next?.absoluteString == bookURL.absoluteString + "&page=2")

        let people = """
        <h3>Найденные писатели (1 - 1 из 1):</h3><ul>
        <li><a href="/a/17">О. <span>Сад</span>ов</a> (через синоним <a href="/a/84">Цветок</a>) (3 книги) (1 перевод)</li>
        </ul>
        """
        let matches = try CatalogDates.webSearch(people,from:authorURL)
        precondition(matches.authors.map(\.id) == ["17"] && matches.authors[0].name == "О. Садов")
        precondition(matches.authors[0].count == "3 книги · 1 перевод" && matches.next == nil && matches.books.isEmpty)
        let empty = try CatalogDates.webSearch(#"<form action="/booksearch"></form><p>Ничего не найдено.</p>"#,from:bookURL)
        precondition(empty.books.isEmpty && empty.next == nil)
        for invalid in [people, "<html>Ошибка доступа</html>", "<h3>Найденные книги</h3><ul>", "<div id='sidebar-right'>" + books] {
            precondition((try? CatalogDates.webSearch(invalid,from:bookURL)) == nil)
        }
        print("Direct web search, aliases, pagination, missing results and sidebar isolation passed")
    }
}

extension CoreTests {
    static func testWebLists() throws {
        let recent = """
        <h1 class="title">Последние поступления</h1>
        <h4>03.01.2026</h4>
        <div class="g-example"><p class="genre"><a href="/g/17" class="genre" name="example">Рассказы</a></p>
        <input name="bchk31"> - <a href="/b/31">Письмо</a> (пер. <a href="/a/15">Переводчик</a>)
        (<a href="/s/7"><span class=h8>Акварели</span></a> - 8) <span style=size>384K</span>
        <a href="/b/31/epub">(epub)</a> - <a href="/a/28">Мария Речная</a><p><p>О маяке.</p></p></div>
        <h4>02.01.2026</h4>
        <div class="g-example"><p class="genre"><a href="/g/17" class="genre" name="example">Рассказы</a></p>
        <a href="/b/32">Флаг</a> <span style=size>227K</span> <a href="/b/32/download">(скачать pdf)</a></div>
        <div class="item-list"><a href="/new?page=1&amp;unused=drop">2</a></div>
        <div id="sidebar-right"><a href="/b/990">Вне списка</a> <span style=size>2K</span></div>
        """
        let arrivals = try CatalogDates.webList(recent,from:Flibusta.newBooks)
        precondition(arrivals.books.map(\.id) == ["31","32"])
        precondition(arrivals.books.map(\.addedDay) == ["2026-01-03","2026-01-02"])
        let book = arrivals.books[0]
        precondition(book.genre == "Рассказы" && book.author == "Мария Речная" && book.blurb == "О маяке.")
        precondition(book.needsDetails && book.series == "Акварели" && book.seriesURL?.path == "/s/7")
        precondition(book.links[.epub]?.path == "/b/31/epub" && arrivals.books[1].links[.pdf]?.path == "/b/32/download")
        precondition(arrivals.next?.query == "sa=on&page=1")
        let groups = try CatalogDates.webList(recent,from:Flibusta.newGenres)
        precondition(groups.sections.count == 1 && groups.sections.first?.url.path == "/g/example")
        precondition(groups.books.isEmpty && groups.next?.query == "page=1")

        let author = """
        <h1 class="title">Мария Речная</h1><a href="/b/111">Предисловие</a><span style=size>1K</span>
        <form method="POST" action="/a/28"><a href="/b/31">Письмо</a> <span style=size>384K</span>
        <a href="/b/31/fb2">(fb2)</a><br><a href="/b/31">Повтор</a> <span style=size>1K</span></form>
        <h3>Впечатления</h3><a href="/b/991">Из отзывов</a> <span style=size>3K</span>
        """
        let works = try CatalogDates.webList(author,from:Flibusta.base.appendingPathComponent("a/28"))
        precondition(works.books.count == 1 && works.books.first?.author == "Мария Речная")
        precondition(works.books.first?.links[.fb2]?.path == "/b/31/fb2")
        let series = """
        <h1 class="title">Акварели</h1><table><tr><td><b>Авторы:</b></td><td><a href="/a/28">Мария Речная</a></td></tr></table>
        <form action="/s/7"></form><input name="bchk31"> - 1. <a href="/b/31">Письмо</a>
        (пер. <a href="/a/15">Переводчик</a>) <span style=size>384K</span> <a href="/b/31/epub">(epub)</a>
        """
        let volumes = try CatalogDates.webList(series,from:Flibusta.base.appendingPathComponent("s/7"))
        precondition(volumes.books.count == 1 && volumes.books[0].series == "Акварели")
        precondition(volumes.books[0].author == "Мария Речная")
        precondition((try? CatalogDates.webList("<h1 class=\"title\">Вход</h1>",from:Flibusta.newBooks)) == nil)
    }
}
