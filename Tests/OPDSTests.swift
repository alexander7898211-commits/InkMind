import Foundation

extension CoreTests {
    static func testOPDS() throws {
        guard let url = Flibusta.search("  Ёж   & +  ",scope:.books) else { preconditionFailure() }
        let params = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems
        precondition(params?.last?.value == "еж & +" && params?.count == 2)
        precondition(!url.absoluteString.contains("+"))
        precondition(Flibusta.search(" ",scope:.authors) == nil)
        precondition(Flibusta.search("Белова",scope:.authors)?.query?.contains("searchType=authors") == true)
        for link in ["http://flibusta.is/b/1/download","https://flibusta.is.evil.example/b/2/download",
                     "//other.example/opds/search","file:///tmp/x","https://user@flibusta.is/b/1",
                     "https://flibusta.is:123/b/5","/admin"] {
            precondition(Flibusta.link(link,in:url) == nil)
        }
        precondition(Flibusta.link("https://static.flibusta.is:443/converter/get/convert?out=epub",in:url) != nil)
        precondition(Flibusta.link("https://static.flibusta.is/b.fb2/title.fb2.zip",in:url) != nil)
        let feed = """
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:dc="http://purl.org/dc/terms/">
          <link rel="next" href="/opds/search?searchTerm=next&amp;pageNumber=1"/>
          <entry><title>Звёздный порт</title>
            <author><name>Белова Ирина</name></author><author><name>Иванов Никита</name></author>
            <category label="Фантастика"/><dc:language>ru</dc:language><dc:issued>2025</dc:issued>
            <content type="text/html">&lt;p&gt;О звёздах &amp;amp; море.&lt;/p&gt;&lt;br/&gt;Год издания: 2025&lt;br/&gt;Размер: 20 Kb</content>
            <link rel="http://opds-spec.org/image" href="/i/42/cover.jpg"/>
            <link rel="http://opds-spec.org/acquisition/open-access" type="application/fb2+zip" href="/b/42/fb2/opds"/>
            <link rel="http://opds-spec.org/acquisition/open-access" type="application/epub+zip" href="/b/42/epub/opds"/>
            <link rel="http://opds-spec.org/acquisition/sample" type="application/pdf" href="/b/42/download"/>
            <link rel="alternate" href="/b/42"/>
          </entry>
          <entry><title>Скан</title><content>Формат: pdf</content>
            <link rel="http://opds-spec.org/acquisition/open-access" type="application/pdf" href="/b/43/download"/>
          </entry>
          <entry><title>Рассказ</title><summary><![CDATA[<p>История.</p>]]></summary>
            <link rel="http://opds-spec.org/acquisition" type="application/fb2+zip" href="/b/44/download"/>
          </entry>
          <entry><title>Белова Ирина</title><content type="text">2 книги</content>
            <link type="application/atom+xml;profile=opds-catalog" href="/opds/author/31"/>
          </entry>
        </feed>
        """
        let page = try OPDSParser.parse(Data(feed.utf8),from:url)
        precondition(page.books.count == 3 && page.authors.count == 1)
        let first = page.books[0]
        precondition(first.formats == [.epub,.fb2] && first.sourceID == "flibusta:42")
        let legacy = Classic(id:42,path:"book.txt",title:first.title,author:first.author,genre:first.genre,words:3,bytes:12,digest:"")
        precondition(legacy.sourceID == "victorvwier/russian_literature/42")
        precondition(CatalogOrigin(sourceID:legacy.sourceID) == .github)
        precondition(CatalogOrigin(sourceID:first.sourceID) == .flibusta)
        precondition(CatalogOrigin(sourceID:nil) == nil && CatalogOrigin(sourceID:"personal") == nil)
        precondition(first.blurb == "О звёздах & море." && first.genre == "Фантастика")
        precondition(first.cover?.absoluteString == "https://flibusta.is/i/42/cover.jpg")
        try testEditionArt(first)
        precondition(first.year == "2025" && first.language == "ru" && first.author == "Белова Ирина, Иванов Никита")
        precondition(page.books[1].formats == [.pdf] && page.books[1].blurb.isEmpty && page.books[1].cover == nil)
        precondition(page.books[2].formats == [.fb2] && page.books[2].blurb == "История.")
        precondition(page.authors[0].books.path == "/opds/author/31/alphabet")
        precondition(page.next?.query == "searchTerm=next&pageNumber=1")
        var merged = OPDSPage()
        merged.append(page)
        merged.append(page)
        precondition(merged.books.count == 3 && merged.authors.count == 1)
        for invalid in ["<html>login</html>","<feed><entry>", "<!DOCTYPE feed><feed/>"] {
            precondition((try? OPDSParser.parse(Data(invalid.utf8),from:url)) == nil)
        }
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
        print("OPDS search, book cards, format selection, archive extraction and import passed")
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
        let groups = """
        <feed><title>Жанры</title>
        <entry><title>Проза</title><content>Книги в жанре Проза</content>
          <link href="/opds/genres/%D0%9F%D1%80%D0%BE%D0%B7%D0%B0" type="application/atom+xml;profile=opds-catalog" /></entry>
        <entry><title>Сказка</title><content>15 новых книг</content>
          <link href="/opds/new/0/newgenres/12" type="application/atom+xml;profile=opds-catalog" /></entry>
        <entry><title>Реклама</title><link href="//example.org/opds/genres/fiction" type="application/atom+xml" /></entry>
        </feed>
        """
        let result = try OPDSParser.parse(Data(groups.utf8),from:Flibusta.genres)
        var merged = OPDSPage()
        merged.append(result)
        merged.append(result)
        precondition(merged.sections.count == 2 && merged.title == "Жанры")
        precondition(merged.sections[0].count.isEmpty && merged.sections[1].count == "15 новых книг")
        let index = """
        <h3>Проза</h3><ul><li> <a name="prose"><a href="/g/prose">Роман</a> (prose) - 234
        </ul><h3>Поэзия</h3><li> <a href="/g/verse">Лирика</a> (verse) - 29
        """
        let fallback = try CatalogDates.genres(index)
        precondition(fallback.sections.map(\.title) == ["Проза","Поэзия"])
        let genres = try CatalogDates.genres(index,group:merged.sections[0].url.lastPathComponent)
        precondition(genres.sections.count == 1 && genres.sections[0].count == "234")
        let books = """
        <h1 class="title">Роман</h1><h4>29.02.2024</h4>
        <h5><a href="/a/41">Ирина Белова</a></h5><a href="/b/52">Север [с иллюстрациями]</a><br>
        <a href="/b/53">Юг</a><br><div class="item-list"><a href="/g/7?page=1">2</a>
        """
        let list = try CatalogDates.books(books,from:genres.sections[0].url)
        precondition(list.books.count == 2 && list.books[1].author == "Ирина Белова")
        precondition(list.books[0].illustrations == .listed && list.books[1].illustrations == .unknown && list.books[1].needsDetails)
        precondition(list.books[0].addedDay == "2024-02-29" && list.next?.query == "page=1")
        let details = """
        <script>var bookId = 52</script><a href="/a/41">Ирина Белова</a>
        <a href="/b/52/fb2">(fb2)</a><a href="/b/52/epub">(epub)</a>
        <a href="/b/53/pdf">(pdf)</a><a href="https://example.org/b/52/docx">(docx)</a>
        издание 1991 г. Добавлена: 29.02.2024 <img src="/i/52/52/img.jpg" alt="Cover image"/>
        <h2>Аннотация</h2><p>Книга о море.</p><hr/><p>Текст отзыва</p>
        """
        let full = try CatalogDates.details(details,for:list.books[0])
        precondition(!full.needsDetails && full.year == "1991" && full.formats == [.epub,.fb2])
        precondition(full.cover?.path == "/i/52/52/img.jpg" && full.blurb == "Книга о море.")
        precondition((try? CatalogDates.details(details,for:list.books[1])) == nil)
        let saved = try JSONDecoder().decode(OPDSBook.self,from:JSONEncoder().encode(full))
        precondition(saved.links == full.links && saved.id == full.id)
        let newItems = """
        <feed><title>Новинки</title><link rel="next" href="/opds/new/1/new/"/>
        <entry><title>Луна</title><updated>2026-03-19T10:00:00+01:00</updated>
        <link href="/opds/sequencebooks/8" rel="related" type="application/atom+xml"/>
        <content><![CDATA[<p>История.</p><br/>Формат: fb2<br/>Серия: Мир #2<br/>]]></content>
        <link href="/b/52" rel="alternate"/></entry></feed>
        """
        let latest = try OPDSParser.parse(Data(newItems.utf8),from:Flibusta.newBooks)
        precondition(latest.books[0].addedDay == nil && latest.books[0].series == "Мир #2")
        precondition(latest.books[0].seriesURL?.path == "/opds/sequencebooks/8")
        precondition(latest.next?.absoluteString == "https://flibusta.is/opds/new/1/new/")
        let days = CatalogDates.additions("""
        <h4>03.01.2026</h4><input name="bchk52"><h4>02.01.2026</h4><input name="bchk51">
        <h4>31.02.2025</h4><input name="bchk48">
        """)
        precondition(days == ["52":"2026-01-03","51":"2026-01-02"])
    }
}
