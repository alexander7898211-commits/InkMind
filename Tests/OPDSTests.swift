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
}
