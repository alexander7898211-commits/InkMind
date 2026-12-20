import Foundation

enum OPDSFailure: LocalizedError {
    case unavailable, badFeed, wrongFile, tooLarge
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Сервер «Флибусты» не отдал данные. Проверьте доступ к каталогу и повторите попытку."
        case .badFeed: return "Не удалось прочитать страницу «Флибусты». Проверьте доступ к сайту и повторите попытку."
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

struct OPDSAuthor: Identifiable, Codable {
    let id: String
    let name: String
    let count: String
    var books: URL { Flibusta.base.appendingPathComponent("a/\(id)").appending(queryItems:[URLQueryItem(name:"order",value:"a")]) }
}

struct OPDSSection: Identifiable, Hashable, Codable {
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

    func directFile(_ format:OPDSFormat) -> URL? {
        guard Flibusta.validID(id), let url = links[format], Flibusta.trusted(url),
              url.host == Flibusta.base.host, url.query == nil,
              url.path == "/b/\(id)/\(format.rawValue)" || url.path == "/b/\(id)/download" else { return nil }
        return url
    }

    // Preserve the saved edition, title and cover across upgrades. Re-read the
    // page for legacy links, so the site decides which formats are available.
    var directEdition:Self {
        let safeLinks = links.filter { directFile($0.key) != nil }
        let safeCover = cover.flatMap { Flibusta.trusted($0) ? $0 : nil }
        let safeSeries = seriesURL.flatMap { url -> URL? in
            guard Flibusta.trusted(url), url.host == Flibusta.base.host, url.path.hasPrefix("/s/"),
                  Flibusta.validID(url.lastPathComponent) else { return nil }
            return url
        }
        let reload = links.count != safeLinks.count || safeSeries != seriesURL || safeCover != cover
        return Self(id:id,title:title,author:author,genre:genre,year:year,language:language,
                    blurb:blurb,cover:safeCover,links:safeLinks,series:series,seriesURL:safeSeries,
                    addedDay:addedDay,needsDetails:needsDetails || reload || safeLinks.isEmpty)
    }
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

struct OPDSPage: Codable {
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
    static let genres = base.appendingPathComponent("g")
    static let newGenres = base.appendingPathComponent("new")
    static let newBooks = newGenres.appending(queryItems:[URLQueryItem(name:"sa",value:"on")])

    static func validID(_ value:String) -> Bool {
        (1...12).contains(value.utf8.count) && value.first != "0" &&
            value.utf8.allSatisfy { (48...57).contains($0) }
    }

    // Group names identify sections inside /g. Only the index itself goes over the network.
    static func group(_ name:String) -> URL {
        genres.appending(queryItems:[URLQueryItem(name:"group",value:name)])
    }

    static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of:"ё",with:"е")
            .split(whereSeparator:\.isWhitespace).joined(separator:" ")
    }

    static func search(_ query: String, scope: Scope) -> URL? {
        let term = normalized(query)
        guard !term.isEmpty, term.count <= 200,
              let value = term.addingPercentEncoding(withAllowedCharacters:.alphanumerics) else { return nil }
        let filter = scope == .authors ? "cha" : "chb"
        return URL(string:"https://flibusta.is/booksearch?ask=\(value)&\(filter)=on")
    }

    // Apply this to initial requests, redirects and final responses. Keep old feed
    // URLs stored in favorites out of the transport, including file suffixes.
    static func trusted(_ url: URL) -> Bool {
        guard url.scheme == "https", url.port == nil || url.port == 443,
              url.user == nil, url.password == nil, url.fragment == nil,
              url.absoluteString.utf8.count < 4096 else { return false }
        let path = url.path
        let decoded = path.removingPercentEncoding ?? path
        guard !decoded.contains("\\"), !decoded.split(separator:"/").contains(where:{
            $0 == ".." || $0 == "." || $0.lowercased() == "opds"
        }) else { return false }
        switch url.host {
        case "flibusta.is":
            return path == "/booksearch" || path == "/new" || path == "/g" ||
                ["/g/","/i/","/ib/","/b/","/a/","/s/"].contains(where:{ path.hasPrefix($0) })
        case "static.flibusta.is":
            return ["/b.","/b/","/converter/","/i/","/ib/"].contains(where:{ path.hasPrefix($0) })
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
