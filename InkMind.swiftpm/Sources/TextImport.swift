import Foundation

struct BookText {
    var title = ""
    var author = ""
    var sections: [String] = []
    var cover: Data?
    private var length = 0

    mutating func append(_ text: String) throws {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        length += cleaned.utf8.count
        guard length <= 10_000_000, sections.count < 4000 else { throw BookError.tooLarge }
        var rest = cleaned[...]
        while !rest.isEmpty {
            let prefix = rest.prefix(8000)
            var end = prefix.endIndex
            if end < rest.endIndex {
                let tail = prefix.suffix(3000)
                end = tail.lastIndex(of: "\n") ?? tail.lastIndex(of: " ") ?? end
            }
            let section = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !section.isEmpty { sections.append(section) }
            rest = rest[end...].drop(while: { $0.isWhitespace })
        }
    }

    static func decode(_ data: Data, type: String) throws -> BookText {
        var book = BookText()
        switch type {
        case "txt":
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251) else {
                throw BookError.invalid
            }
            try book.append(text.replacingOccurrences(of: "\r\n", with: "\n"))
        case "fb2":
            let xml = try BookXML.read(data, kind: .fb2)
            book.title = xml.title
            book.author = xml.author
            book.cover = xml.cover
            try book.append(xml.text)
        case "epub":
            var archive = try EPUBArchive(data)
            let container = try BookXML.read(archive.read("META-INF/container.xml"), kind: .metadata)
            let opf = container.packagePath
            let package = try BookXML.read(archive.read(opf), kind: .metadata)
            book.title = package.title
            book.author = package.author
            if let href = package.manifest[package.coverID] {
                book.cover = try? archive.read(try resolve(href, relativeTo: opf))
            }
            for id in package.spine {
                guard let href = package.manifest[id] else { continue }
                let path = try resolve(href, relativeTo: opf)
                let chapter = try BookXML.read(archive.read(path), kind: .xhtml)
                try book.append(chapter.text)
            }
        default: throw BookError.unsupported
        }
        guard !book.sections.isEmpty else { throw BookError.noText }
        return book
    }

    private static func resolve(_ href: String, relativeTo file: String) throws -> String {
        let raw = String(href.prefix(while: { $0 != "#" && $0 != "?" }))
        let name = raw.removingPercentEncoding ?? raw
        var parts = Array(file.split(separator: "/").dropLast())
        if name.hasPrefix("/") { parts.removeAll() }
        for item in name.split(separator: "/") where item != "." {
            if item == ".." {
                guard !parts.isEmpty else { throw BookError.invalid }
                parts.removeLast()
            } else { parts.append(item) }
        }
        return parts.joined(separator: "/")
    }
}

private final class BookXML: NSObject, XMLParserDelegate {
    enum Kind { case metadata, fb2, xhtml }
    private var kind = Kind.metadata
    private var tags: [String] = []
    private var buffer = ""
    private var captureCover = false
    private var blocks = Set(["p","div","section","h1","h2","h3","h4","h5","h6","li","v","subtitle","title","br","blockquote","tr","empty-line"])
    var title = "", author = "", text = "", packagePath = "", coverID = ""
    var cover: Data?
    var manifest: [String:String] = [:]
    var spine: [String] = []

    static func read(_ data: Data, kind: Kind) throws -> BookXML {
        var input = data
        // Disallow user-defined entities, including internal expansion.
        guard !data.contains(0) else { throw BookError.invalid }
        if let source = String(data: data, encoding: .utf8) {
            guard !source.localizedCaseInsensitiveContains("<!ENTITY") else { throw BookError.invalid }
            if kind == .xhtml {
                input = Data(source.replacingOccurrences(of: "&nbsp;", with: " ")
                    .replacingOccurrences(of: "&mdash;", with: "—")
                    .replacingOccurrences(of: "&ndash;", with: "–")
                    .replacingOccurrences(of: "&laquo;", with: "«")
                    .replacingOccurrences(of: "&raquo;", with: "»").utf8)
            }
        } else if data.range(of: Data("<!ENTITY".utf8)) != nil {
            throw BookError.invalid
        }
        let doc = BookXML()
        doc.kind = kind
        let parser = XMLParser(data: input)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = doc
        guard parser.parse() else { throw BookError.invalid }
        doc.title = String(doc.title.prefix(250))
        doc.author = String(doc.author.prefix(200))
        return doc
    }

    private var isContent: Bool {
        kind != .metadata && tags.contains("body") && !tags.contains("style") && !tags.contains("script")
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes a: [String: String] = [:]) {
        guard tags.count < 128, spine.count < 10000 else { parser.abortParsing(); return }
        let tag = elementName.lowercased()
        tags.append(tag)
        buffer = ""
        if kind == .metadata {
            switch tag {
            case "rootfile": if packagePath.isEmpty { packagePath = a["full-path"] ?? "" }
            case "item":
                if let id = a["id"], let href = a["href"] {
                    if a["media-type"] == "application/xhtml+xml" || a["media-type"] == "text/html" ||
                        a["media-type"]?.hasPrefix("image/") == true { manifest[id] = href }
                    if a["properties"]?.contains("cover-image") == true { coverID = id }
                }
            case "meta": if a["name"] == "cover" { coverID = a["content"] ?? "" }
            case "itemref": if let id = a["idref"], a["linear"] != "no" { spine.append(id) }
            default: break
            }
        } else if kind == .fb2 {
            if tag == "image", tags.contains("coverpage"),
               let value = a.first(where: { $0.key == "href" || $0.key.hasSuffix(":href") })?.value {
                coverID = String(value.drop(while: { $0 == "#" }))
            }
            if tag == "binary" { captureCover = !coverID.isEmpty && a["id"] == coverID }
        }
        if isContent && blocks.contains(tag) { lineBreak() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if isContent {
            let trim = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trim.isEmpty {
                if string.first?.isWhitespace == true && text.last?.isWhitespace == false { text += " " }
                text += trim.replacingOccurrences(of: "\n", with: " ")
                if string.last?.isWhitespace == true { text += " " }
            } else if text.last?.isWhitespace == false { text += " " }
        } else if captureCover || (kind != .xhtml && tags.last != "binary" && buffer.utf8.count < 1024) {
            buffer += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let string = String(data: CDATABlock, encoding: .utf8) { self.parser(parser, foundCharacters: string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard let tag = tags.last else { return }
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .metadata {
            if tag == "title", title.isEmpty { title = value }
            if tag == "creator", author.isEmpty { author = value }
        } else if kind == .fb2 && tags.contains("title-info") {
            if tag == "book-title" { title = value }
            if tags.contains("author"), ["first-name","middle-name","last-name","nickname"].contains(tag), !value.isEmpty {
                author += (author.isEmpty ? "" : " ") + value
            }
        }
        if tag == "binary" && captureCover {
            cover = Data(base64Encoded: value, options: .ignoreUnknownCharacters)
            captureCover = false
        }
        if isContent && blocks.contains(tag) { lineBreak() }
        tags.removeLast()
        buffer = ""
    }

    private func lineBreak() {
        if !text.isEmpty && text.last != "\n" { text += "\n" }
    }
}
