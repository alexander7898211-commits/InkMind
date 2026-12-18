import Foundation

enum OPDSFailure: LocalizedError {
    case unavailable, badFeed, wrongFile, tooLarge
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Сервер «Флибусты» не отдал данные. Проверьте доступ к каталогу и повторите попытку."
        case .badFeed: return "Вместо каталога пришёл некорректный ответ. Попробуйте ещё раз позже."
        case .wrongFile: return "Вместо книги пришёл другой файл. Попробуйте другой формат или издание."
        case .tooLarge: return "Файл слишком большой. Попробуйте другой формат издания."
        }
    }
}

enum OPDSFormat: String, CaseIterable, Codable {
    // The order here is also the preference for the one-tap download.
    case epub, fb2, pdf, docx, rtf, txt, html, djvu, mobi

    var label: String { self == .djvu ? "DjVu" : rawValue.uppercased() }
    var external: Bool { self == .djvu || self == .mobi }
    var limit: Int { (self == .pdf || self == .djvu ? 150 : (self == .epub || self == .mobi ? 64 : 16)) * 1024 * 1024 }

    static func match(_ mime: String, link: URL) -> Self? {
        switch mime.lowercased().components(separatedBy:";")[0] {
        case "application/epub+zip", "application/epub": return .epub
        case "application/fb2+zip", "application/x-fictionbook+xml", "application/fb2+xml", "application/fb2": return .fb2
        case "application/pdf": return .pdf
        case "application/vnd.openxmlformats-officedocument.wordprocessingml.document": return .docx
        case "application/rtf+zip", "application/rtf", "text/rtf": return .rtf
        case "application/txt+zip", "text/plain": return .txt
        case "application/html+zip": return .html
        case "application/djvu", "image/x-djvu", "image/vnd.djvu", "image/djvu": return .djvu
        case "application/x-mobipocket-ebook": return .mobi
        default:
            let path = link.pathComponents
            guard path.count == 5, path.last == "opds" else { return nil }
            return Self(rawValue:path[3])
        }
    }

    // Only the chosen document is read from the archive. Never use a remote filename on disk.
    func document(_ bytes: Data) throws -> Data {
        guard bytes.count <= limit else { throw OPDSFailure.tooLarge }
        let zip = bytes.starts(with:[0x50,0x4b,3,4])
        var file = bytes
        if self == .epub || self == .docx {
            guard zip else { throw OPDSFailure.wrongFile }
            let archive = try EPUBArchive(bytes)
            guard archive.paths.contains(self == .epub ? "META-INF/container.xml" : "word/document.xml")
            else { throw OPDSFailure.wrongFile }
        } else if zip {
            var archive = try EPUBArchive(bytes)
            let matches = archive.paths.filter { path in
                let ext = (path as NSString).pathExtension.lowercased()
                return ext == rawValue || (self == .html && ext == "htm")
            }
            guard matches.count == 1, let member = matches.first else { throw OPDSFailure.wrongFile }
            file = try archive.read(member)
        } else if self == .html {
            // HTML is offered by the converter only in ZIPs. A bare web page can be an error page.
            throw OPDSFailure.wrongFile
        }
        guard !file.isEmpty else { throw OPDSFailure.wrongFile }
        let prefix = String(decoding:file.prefix(2048),as:UTF8.self).lowercased()
        switch self {
        case .pdf: guard prefix.contains("%pdf-") else { throw OPDSFailure.wrongFile }
        case .fb2: guard prefix.contains("<fictionbook") else { throw OPDSFailure.wrongFile }
        case .rtf: guard prefix.hasPrefix("{\\rtf") else { throw OPDSFailure.wrongFile }
        case .txt:
            guard !prefix.contains("<html"), !prefix.contains("<!doctype"), !prefix.contains("<body"),
                  !prefix.contains("\0") else { throw OPDSFailure.wrongFile }
        case .djvu: guard prefix.hasPrefix("at&tform") else { throw OPDSFailure.wrongFile }
        case .mobi:
            guard file.count > 68, String(decoding:file[60..<68],as:UTF8.self) == "BOOKMOBI"
            else { throw OPDSFailure.wrongFile }
        case .epub, .docx, .html: break
        }
        return file
    }
}

struct OPDSAuthor: Identifiable {
    let id: String
    let name: String
    let count: String
    var books: URL { Flibusta.base.appendingPathComponent("opds/author/\(id)/alphabet") }
}

struct OPDSSection: Identifiable, Hashable {
    let title: String
    let count: String
    let url: URL
    var id: URL { url }
}

struct OPDSBook: Identifiable, Codable {
    let id: String
    let title: String
    let author: String
    let genre: String
    let year: String
    let language: String
    let blurb: String
    let cover: URL?
    let links: [OPDSFormat:URL]
    var series = ""
    var seriesURL: URL?
    var addedDay: String?
    var needsDetails = false
    var illustrations: EditionIllustrations { .catalog(title:title, blurb:blurb, formats:formats) }
    var sourceID: String { CatalogOrigin.flibusta.prefix + id }
    var formats: [OPDSFormat] { OPDSFormat.allCases.filter { links[$0] != nil } }
}

// Catalogue artwork is usually just the cover. An unmarked edition may still have pictures.
enum EditionIllustrations: Equatable {
    case listed, absent, textOnly, unknown, inPreview, inconclusive

    private static let without = try! NSRegularExpression(pattern:
        #"(?i)\b(?:без (?:иллюстраций|рисунков|картинок)|иллюстрации (?:отсутствуют|удалены|не включены)|нет иллюстраций|unillustrated|without illustrations)\b"#)
    private static let withArt = try! NSRegularExpression(pattern:
        #"(?i)\b(?:с (?:\d{1,4} )?(?:(?:цв\.?|цветными|авторскими|оригинальными|черно-белыми|многочисленными) )?(?:иллюстрациями|рисунками|картинками)|иллюстрированн(?:ое издание|ая версия|ая книга|ый вариант)|illustrated|with illustrations)\b"#)
    private static let credit = try! NSRegularExpression(pattern:
        #"(?i)(?:^|[.!?]\s+)(?:иллюстратор\s*[:—–-]|(?:иллюстрации|рисунки)(?:\s*[:—–-]| (?:автора|художника|художницы)\b)|(?:в (?:книге|издании)|(?:книга|издание) содержит) (?:более )?[1-9]\d{0,3} (?:цветных )?(?:иллюстраци(?:й|я|и|ю)|рисунков)\b|(?:книга|издание) иллюстрирован[ао]\b)"#)
    private static let context = try! NSRegularExpression(pattern:
        #"(?:^|[.!?]\s+)(?:(?:данное |это |настоящее |новое )?(?:книга|версия|издание|файл|текст) (?:представлен[ао]? |выходит |издан[ао]? )?)?$"#)

    static func catalog(title:String, blurb:String, formats:[OPDSFormat]) -> Self {
        if formats == [.txt] { return .textOnly }
        func check(_ input:String, description:Bool) -> Self {
            let text = Flibusta.normalized(input)
            let span = NSRange(text.startIndex...,in:text)
            guard span.length > 0 else { return .unknown }
            // A character in the plot can own a picture book. Only accept descriptions
            // that refer to the current edition or start a separate metadata sentence.
            func matches(_ rule:NSRegularExpression) -> Bool {
                guard let hit = rule.firstMatch(in:text,range:span) else { return false }
                if !description || hit.range.location == 0 { return true }
                let prefix = NSRange(location:0,length:hit.range.location)
                return context.firstMatch(in:text,range:prefix) != nil
            }
            let negative = matches(without)
            let positive = matches(withArt) || credit.firstMatch(in:text,range:span) != nil
            if negative == positive { return .unknown }
            return positive ? .listed : .absent
        }
        let label = check(title,description:false)
        return label == .unknown ? check(blurb,description:true) : label
    }

    var hasArt: Bool { self == .listed || self == .inPreview }
}

// Inspect complete tags only, even when the network splits a tag or a UTF-8 character.
// Never load image URLs or keep the book's text. A short sample can prove presence only.
struct IllustrationProbe {
    static let limit = 128 * 1024
    private let id: String
    private let cover: String?
    private var tag = [UInt8]()
    private var inBook = false
    private(set) var count = 0
    private static let bookStart = try! NSRegularExpression(
        pattern:#"^<(?:h[1-6]|p|div|span)\s[^>]*?\bclass\s*=\s*['"]?book(?:['"\s>])"#)
    private static let picture = try! NSRegularExpression(
        pattern:#"\ssrc\s*=\s*['"](?:https://(?:static\.)?flibusta\.is)?/ib?/\d{1,4}/(\d{1,12})/([^/"'?#]{1,256}\.(?:png|jpe?g|gif|webp|avif))(?:\?[^"'<>]*)?['"]"#)

    init(_ book: OPDSBook) {
        id = book.id
        cover = book.cover?.lastPathComponent.lowercased()
    }

    mutating func read(_ byte: UInt8) -> EditionIllustrations? {
        count += 1
        if byte == 60 { tag.removeAll(keepingCapacity:true) }
        if byte == 60 || !tag.isEmpty {
            if tag.count < 2048 { tag.append(byte) } else { tag.removeAll(keepingCapacity:true) }
            if byte == 62 {
                defer { tag.removeAll(keepingCapacity:true) }
                if let result = inspect() { return result }
            }
        }
        return count >= Self.limit ? .inconclusive : nil
    }

    private mutating func inspect() -> EditionIllustrations? {
        let text = String(decoding:tag,as:UTF8.self).lowercased()
        if text == "</body>" || text.contains("id=\"sidebar-right\"") { return .inconclusive }
        let span = NSRange(text.startIndex...,in:text)
        if !inBook {
            inBook = Self.bookStart.firstMatch(in:text,range:span) != nil
            return nil
        }
        guard text.hasPrefix("<img "), !text.contains("cover image"),
              let match = Self.picture.firstMatch(in:text,range:span),
              (text as NSString).substring(with:match.range(at:1)) == id else { return nil }
        let value = (text as NSString).substring(with:match.range(at:2))
        let name = value.removingPercentEncoding ?? value
        guard name != cover, !name.contains("cover"), !name.contains("облож"),
              !name.hasPrefix("logo"), !name.hasPrefix("znak") else { return nil }
        return .inPreview
    }
}

struct OPDSPage {
    var authors = [OPDSAuthor]()
    var books = [OPDSBook]()
    var next: URL?
    var sections = [OPDSSection]()
    var title = ""

    mutating func append(_ page: OPDSPage) {
        var knownAuthors = Set(authors.map(\.id)), knownBooks = Set(books.map(\.id))
        authors += page.authors.filter { knownAuthors.insert($0.id).inserted }
        books += page.books.filter { knownBooks.insert($0.id).inserted }
        var knownSections = Set(sections.map(\.id))
        sections += page.sections.filter { knownSections.insert($0.id).inserted }
        if title.isEmpty { title = page.title }
        next = page.next
    }
}

enum Flibusta {
    enum Scope: String { case books, authors }
    static let base = URL(string:"https://flibusta.is")!
    static let genres = base.appendingPathComponent("opds/genres")
    static let newBooks = base.appendingPathComponent("opds/new/0/new")
    static let newGenres = base.appendingPathComponent("opds/newgenres")

    static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of:"ё",with:"е")
            .split(whereSeparator:\.isWhitespace).joined(separator:" ")
    }

    static func search(_ query: String, scope: Scope) -> URL? {
        let term = normalized(query)
        guard !term.isEmpty, term.count <= 200,
              let value = term.addingPercentEncoding(withAllowedCharacters:.alphanumerics) else { return nil }
        return URL(string:"https://flibusta.is/opds/search?searchType=\(scope.rawValue)&searchTerm=\(value)")
    }

    static func trusted(_ url: URL) -> Bool {
        guard url.scheme == "https", url.port == nil || url.port == 443,
              url.user == nil, url.password == nil, url.fragment == nil,
              !url.pathComponents.contains(".."), !url.path.contains("\\") else { return false }
        let path = url.path
        switch url.host {
        case "flibusta.is": return path.hasPrefix("/opds/") || path.hasPrefix("/i/") || path.hasPrefix("/ib/") ||
            path.hasPrefix("/b/") || path == "/g" || path.hasPrefix("/g/") || path == "/new"
        case "static.flibusta.is": return path.hasPrefix("/b.") || path.hasPrefix("/b/") ||
            path.hasPrefix("/converter/") || path.hasPrefix("/i/")
        default: return false
        }
    }

    static func link(_ href: String, in page: URL) -> URL? {
        guard !href.isEmpty, href.utf8.count < 4096,
              let url = URL(string:href,relativeTo:page)?.absoluteURL, trusted(url) else { return nil }
        return url
    }

    static func annotation(_ text: String) -> String {
        var raw = String(text.prefix(16000))
        if let meta = raw.range(of:#"(?i)(?:^|<br\s*/?>|\n)\s*(?:Год издания|Формат|Язык|Размер|Скачиваний)\s*:"#,options:.regularExpression) {
            raw = String(raw[..<meta.lowerBound])
        }
        raw = raw.replacingOccurrences(of:#"<[^<>]{1,512}>"#,with:" ",options:.regularExpression)
        for (escaped, plain) in [("&nbsp;"," "),("&#160;"," "),("&quot;","\""),("&lt;","<"),("&gt;",">"),
                                 ("&laquo;","«"),("&raquo;","»"),("&mdash;","—"),("&amp;","&")] {
            raw = raw.replacingOccurrences(of:escaped,with:plain)
        }
        return String(raw.split(whereSeparator:\.isWhitespace).joined(separator:" ").prefix(3500))
    }
}

// Parse the Atom feed only. No HTML views, remote entities or links to the web edition.
final class OPDSParser: NSObject, XMLParserDelegate {
    private struct Entry {
        var title = "", content = "", summary = "", genre = "", year = "", language = ""
        var authors = [String]()
        var authorID: String?, bookID: String?, image: URL?, thumb: URL?
        var sectionURL: URL?, seriesURL: URL?
        var links = [OPDSFormat:URL]()
    }
    private let url: URL
    private var stack = [String]()
    private var field = ""
    private var item = Entry()
    private var result = OPDSPage()
    private var complete = false
    private init(url: URL) { self.url = url }

    static func parse(_ data: Data, from url: URL) throws -> OPDSPage {
        guard data.count <= 3_000_000, let xml = String(data:data,encoding:.utf8),
              !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else { throw OPDSFailure.badFeed }
        let reader = OPDSParser(url:url)
        let parser = XMLParser(data:data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), reader.complete else { throw OPDSFailure.badFeed }
        return reader.result
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes a: [String:String]) {
        let tag = name.components(separatedBy:":").last ?? name
        stack.append(tag)
        guard stack.count < 32, stack.first == "feed" else { parser.abortParsing(); return }
        if stack.count <= 3 || stack == ["feed","entry","author","name"] { field = "" }
        if stack == ["feed","entry"] { item = Entry() }
        if stack == ["feed","entry","category"], item.genre.isEmpty {
            item.genre = String((a["label"] ?? a["term"] ?? "").prefix(100))
        }
        guard tag == "link", let link = Flibusta.link(a["href"] ?? "",in:url) else { return }
        let rel = a["rel"] ?? ""
        if stack == ["feed","link"], rel == "next", link.host == url.host,
           link.path.hasPrefix("/opds/"), link != url { result.next = link }
        guard stack == ["feed","entry","link"] else { return }
        let path = link.pathComponents
        if link.path.hasPrefix("/i/") || link.path.hasPrefix("/ib/") {
            if rel.hasSuffix("/thumbnail") { item.thumb = link }
            if rel.hasSuffix("/image") || rel == "x-stanza-cover-image" { item.image = link }
        } else if link.path.hasPrefix("/opds/sequencebooks/"), rel == "related" {
            item.seriesURL = link
        } else if path.count == 4, path[1] == "opds", path[2] == "author",
                  rel.isEmpty || rel == "subsection", Int(path[3]) != nil {
            item.authorID = path[3]
        } else if (rel.isEmpty || rel == "subsection"), link.host == url.host,
                  (a["type"] ?? "").hasPrefix("application/atom+xml"),
                  path.count >= 3, path[1] == "opds",
                  ["genres","newgenres","new","genrebooks","sequencebooks"].contains(path[2]) {
            item.sectionURL = link
        } else if path.count >= 3, path[1] == "b", Int(path[2]) != nil {
            if rel == "alternate" { item.bookID = path[2] }
            let relation = rel.replacingOccurrences(of:"https://",with:"http://")
            guard relation == "http://opds-spec.org/acquisition/open-access" ||
                  relation == "http://opds-spec.org/acquisition" else { return }
            item.bookID = path[2]
            if let format = OPDSFormat.match(a["type"] ?? "",link:link) { item.links[format] = link }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { field += string }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { field += String(decoding:data,as:UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        defer { stack.removeLast() }
        if stack == ["feed"] { complete = true }
        if stack == ["feed","title"] { result.title = String(field.trimmingCharacters(in:.whitespacesAndNewlines).prefix(250)) }
        guard stack.count >= 2, stack[1] == "entry" else { return }
        if stack.count == 2 { finishEntry(); return }
        let value = field.trimmingCharacters(in:.whitespacesAndNewlines)
        if stack == ["feed","entry","author","name"], !value.isEmpty { item.authors.append(value) }
        guard stack.count == 3 else { return }
        switch stack[2] {
        case "title": item.title = String(value.prefix(350))
        case "content": item.content = value
        case "summary": item.summary = value
        case "issued": item.year = String(value.prefix(10))
        case "language": item.language = String(value.prefix(10))
        default: break
        }
    }

    private func finishEntry() {
        guard !item.title.isEmpty else { return }
        if let id = item.bookID {
            let text = Flibusta.annotation(item.content)
            let author = item.authors.prefix(4).joined(separator:", ") + (item.authors.count > 4 ? " и др." : "")
            let series = CatalogDates.series(in:item.content)
            result.books.append(OPDSBook(id:id,title:item.title,author:String(author.prefix(240)),
                genre:item.genre,year:item.year,language:item.language,
                blurb:text.isEmpty ? Flibusta.annotation(item.summary) : text,
                cover:item.thumb ?? item.image,links:item.links,series:series,seriesURL:item.seriesURL))
        } else if let id = item.authorID {
            result.authors.append(OPDSAuthor(id:id,name:item.title,count:Flibusta.annotation(item.content)))
        } else if let url = item.sectionURL {
            let count = Flibusta.annotation(item.content)
            result.sections.append(OPDSSection(title:item.title,count:count.first?.isNumber == true ? count : "",url:url))
        }
    }
}
