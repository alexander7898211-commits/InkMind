import Foundation

// Ranges are UTF-16 offsets into one stored section. An empty array also
// means that the converter intentionally left this section without a title.
struct FlowSpan: Codable {
    var start:Int
    var length:Int
    var level:Int
    var centered:Bool
    var note:String?
    var italic:Bool?
    var bold:Bool?
    var range:NSRange {NSRange(location:start,length:length)}
    func fits(_ count:Int)->Bool {start>=0 && start<count && length>0 && length<=count-start}
}

struct BookMedia: Codable {
    var flow:[Int:[FlowSpan]]?
    var headings = [String]()
    var pictures = [Int]()
    var tables = [[[String]]]()
}

// Keep the marker and all surrounding UTF-16 indices, including old annotations.
struct PictureLine {
    let number: Int
    let range: NSRange
    private static let pattern = try? NSRegularExpression(pattern:#"(?m)^[ \t]*⟦Иллюстрация ([0-9]{1,3})⟧[ \t]*$"#)

    static func find(in section: String, available: Set<Int>) -> [PictureLine] {
        guard !available.isEmpty, section.contains("⟦Иллюстрация "), let pattern else { return [] }
        let text = section as NSString
        return pattern.matches(in:section,range:NSRange(location:0,length:text.length)).compactMap { match in
            guard let n = Int(text.substring(with:match.range(at:1))), available.contains(n) else { return nil }
            return PictureLine(number:n,range:match.range)
        }
    }

    static func fit(_ image: CGSize, page: CGSize) -> CGSize? {
        guard image.width > 0, image.height > 0, page.width >= 64, page.height >= 80 else { return nil }
        let scale = min(1.0, min((page.width - 8) / image.width, (page.height * 0.65) / image.height))
        let fitted = CGSize(width:max(1,floor(image.width * scale)),height:max(1,floor(image.height * scale)))
        return fitted.width.isFinite && fitted.height.isFinite ? fitted : nil
    }
}

struct BookText {
    var genre: String?
    var media = BookMedia()
    var images = [Int: Data]()
    private var remainingPictures = 24 * 1024 * 1024

    private mutating func addImage(_ bytes: Data, number: Int) {
        guard number <= 250, !bytes.isEmpty, bytes.count <= remainingPictures else { return }
        remainingPictures -= bytes.count
        media.pictures.append(number)
        images[number] = bytes
    }
    var title = ""
    var author = ""
    var sections: [String] = []
    var cover: Data?
    private var length = 0

    mutating func append(_ text: String, layout: [FlowSpan]? = nil) throws {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        length += cleaned.utf8.count
        guard length <= 10_000_000, sections.count < 4000 else { throw BookError.tooLarge }
        var rest = cleaned[...]
        var offset = text.prefix(while: { $0.isWhitespace }).utf16.count
        var nextMark = 0
        var continued=[FlowSpan]()
        while !rest.isEmpty {
            let prefix = rest.prefix(8000)
            var end = prefix.endIndex
            if end < rest.endIndex {
                let tail = prefix.suffix(3000)
                end = tail.lastIndex(of: "\n") ?? tail.lastIndex(of: " ") ?? end
            }
            let section = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !section.isEmpty {
                if let layout {
                    var spans=[FlowSpan]()
                    let count=section.utf16.count
                    var active=continued
                    continued.removeAll(keepingCapacity:true)
                    while nextMark<layout.count && layout[nextMark].start<offset+count {
                        active.append(layout[nextMark]);nextMark+=1
                    }
                    for var span in active {
                        if span.italic==true || span.bold==true {
                            let end=span.start+span.length
                            if end>offset+count {continued.append(span)}
                            span.start=max(0,span.start-offset)
                            span.length=min(count,end-offset)-span.start
                        } else {span.start-=offset}
                        if span.fits(count) {spans.append(span)}
                    }
                    if media.flow==nil {media.flow=[:]}
                    media.flow?[sections.count]=spans
                }
                sections.append(section)
            }
            let tail=rest[end...].drop(while: { $0.isWhitespace })
            if layout != nil {offset += rest[..<tail.startIndex].utf16.count}
            rest=tail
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
            book.genre = xml.genre
            book.cover = xml.cover
            book.media.headings = xml.headings
            book.media.tables = xml.tables
            for (index, id) in xml.references.enumerated() {
                if let data = xml.binaries[id] { book.addImage(data, number: index + 1) }
            }
            try book.append(xml.text,layout:xml.flow)
        case "epub":
            var archive = try EPUBArchive(data)
            let container = try BookXML.read(archive.read("META-INF/container.xml"), kind: .metadata)
            let opf = container.packagePath
            let package = try BookXML.read(archive.read(opf), kind: .metadata)
            book.title = package.title
            book.author = package.author
            book.genre = package.genre
            if let href = package.manifest[package.coverID] {
                book.cover = try? archive.read(try resolve(href, relativeTo: opf))
            }
            var chapters = [(BookXML, String)]()
            var pictureCount = 0
            for id in package.spine {
                guard let href = package.manifest[id] else { continue }
                let path = try resolve(href, relativeTo: opf)
                let chapter = try BookXML.read(archive.read(path), kind: .xhtml,
                                               images: pictureCount, tables: book.media.tables.count)
                pictureCount += chapter.references.count
                book.media.headings += chapter.headings
                book.media.tables += chapter.tables
                chapters.append((chapter, path))
                try book.append(chapter.text,layout:chapter.flow)
            }
            // Read optional images only after all chapters have passed the archive budget.
            var number = 0
            for (chapter, path) in chapters {
                for src in chapter.references {
                    number += 1
                    if number <= 250, let bytes = try? archive.read(try resolve(src, relativeTo: path)) {
                        book.addImage(bytes, number: number)
                    }
                }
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
    var genre: String?
    private var kind = Kind.metadata
    private var tags: [String] = []
    private var buffer = ""
    private var captureCover = false
    private var binaryID: String?
    var references = [String]()
    var binaries = [String: Data]()
    var tables = [[[String]]]()
    var headings = [String]()
    private var pictureBase = 0, tableBase = 0
    private var row = [String]()
    private var rows = [[String]]()
    private var cellStart = 0
    private var headingStart: Int?
    private var converted=false,center=false
    private var asideID:String?, linkID:String?
    private var asideText="", linkStart=0
    private var spans=[FlowSpan]()
    private var italicStart:Int?,italicDepth=0
    private var boldStart:Int?,boldDepth=0
    private var definitions=[String:String]()
    var flow:[FlowSpan]? {
        guard converted || !spans.isEmpty else{return nil}
        var budget=10_000_000
        return spans.compactMap { span in
            guard let id=span.note else{return span}
            guard let value=definitions[id], !value.isEmpty,value.utf8.count<=budget else{return nil}
            budget-=value.utf8.count
            var match=span
            match.note=value
            return match
        }.sorted{$0.start<$1.start}
    }
    private var tableDepth = 0
    private var blocks = Set(["p","div","section","h1","h2","h3","h4","h5","h6","li","v","subtitle","title","br","blockquote","tr","empty-line"])
    var title = "", author = "", text = "", packagePath = "", coverID = ""
    var cover: Data?
    var manifest: [String:String] = [:]
    var spine: [String] = []

    static func read(_ data: Data, kind: Kind, images: Int = 0, tables: Int = 0) throws -> BookXML {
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
        doc.pictureBase = images
        doc.tableBase = tables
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
            if tag == "binary", let id = a["id"] {
                binaryID = id
                captureCover = (!coverID.isEmpty && id == coverID) || references.contains(id)
            }
        }
        if kind == .xhtml && tag=="body" {converted=a["data-inkmind"]=="flow1"}
        if converted && isContent {
            if tag=="aside",let id=a["id"],id.hasPrefix("fn-") {asideID=id;asideText=""}
            if asideID != nil {return}
            if tag=="a",let href=a["href"],href.hasPrefix("#fn-") {
                linkID=String(href.dropFirst());linkStart=text.utf16.count
            }
            if tag=="h1" || tag=="h2" {center=a["class"]=="center"}
        }
        if isContent && ["strong","b"].contains(tag) {
            if boldDepth==0 {boldStart=text.utf16.count}
            boldDepth+=1
        }
        if isContent && ["em","i","emphasis"].contains(tag) {
            if italicDepth==0 {italicStart=text.utf16.count}
            italicDepth+=1
        }
        if isContent && blocks.contains(tag) { lineBreak() }
        guard isContent else { return }
        if ["title", "h1", "h2", "h3", "h4", "h5", "h6"].contains(tag) {
            headingStart = text.utf16.count
        }
        if ["image", "img"].contains(tag), pictureBase + references.count < 250,
           let src = a["src"] ?? a.first(where: { $0.key == "href" || $0.key.hasSuffix(":href") })?.value {
            references.append(String(src.drop(while: { $0 == "#" })))
            lineBreak()
            text += "⟦Иллюстрация \(pictureBase + references.count)⟧\n"
        }
        if tag == "table" {
            tableDepth += 1
            if tableDepth == 1 {
                rows = []
                lineBreak()
                text += "⟦Таблица \(tableBase + tables.count + 1)⟧\n"
            }
        }
        if tableDepth == 1 {
            if tag == "tr" { row = [] }
            if tag == "td" || tag == "th" {
                if !row.isEmpty { text += "   " }
                cellStart = text.utf16.count
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if asideID != nil {asideText+=string;return}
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
        if let id=asideID {
            if tag=="aside" {definitions[id]=asideText.trimmingCharacters(in:.whitespacesAndNewlines);asideID=nil;asideText=""}
            tags.removeLast()
            return
        }
        if ["strong","b"].contains(tag),boldDepth>0 {
            boldDepth-=1
            if boldDepth==0,let start=boldStart {
                let length=text.utf16.count-start
                if length>0 {spans.append(FlowSpan(start:start,length:length,level:0,centered:false,bold:true))}
                boldStart=nil
            }
        }
        if ["em","i","emphasis"].contains(tag),italicDepth>0 {
            italicDepth-=1
            if italicDepth==0,let start=italicStart {
                let length=text.utf16.count-start
                if length>0 {spans.append(FlowSpan(start:start,length:length,level:0,centered:false,italic:true))}
                italicStart=nil
            }
        }
        if tag=="a",let id=linkID {
            let length=text.utf16.count-linkStart
            if (1...6).contains(length) {
                spans.append(FlowSpan(start:linkStart,length:length,level:0,centered:false,note:id))
            }
            linkID=nil
        }
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .metadata {
            if tag == "title", title.isEmpty { title = value }
            if tag == "creator", author.isEmpty { author = value }
            if tag == "subject", genre == nil, !value.isEmpty { genre = String(value.prefix(60)) }
        } else if kind == .fb2 && tags.contains("title-info") {
            if tag == "book-title" { title = value }
            if tag == "genre", genre == nil, !value.isEmpty {
                let names = ["sf_fantasy": "Фэнтези", "sf": "Фантастика", "sf_space": "Космическая фантастика",
                             "prose_classic": "Классика", "prose_contemporary": "Современная проза",
                             "det_classic": "Детектив", "history": "История", "love": "Роман", "adventure": "Приключения"]
                genre = names[value] ?? String(value.prefix(60)).replacingOccurrences(of: "_", with: " ")
            }
            if tags.contains("author"), ["first-name","middle-name","last-name","nickname"].contains(tag), !value.isEmpty {
                author += (author.isEmpty ? "" : " ") + value
            }
        }
        if tag == "binary" && captureCover {
            if let id = binaryID, let data = Data(base64Encoded: value, options: .ignoreUnknownCharacters) {
                if id == coverID { cover = data }
                if references.contains(id) { binaries[id] = data }
            }
            captureCover = false
        }
        if isContent {
            if let start = headingStart, ["title", "h1", "h2", "h3", "h4", "h5", "h6"].contains(tag) {
                let name = (text as NSString).substring(from: start).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty && name.count < 200 { headings.append(name) }
                if converted && !name.isEmpty {
                    spans.append(FlowSpan(start:start,length:name.utf16.count,level:tag=="h1" ? 1:2,centered:center))
                }
                headingStart = nil
            }
            if tableDepth == 1 {
                if (tag == "td" || tag == "th") && row.count < 100 {
                    let cell = (text as NSString).substring(from: cellStart).trimmingCharacters(in: .whitespacesAndNewlines)
                    row.append(String(cell.prefix(1500)))
                }
                if tag == "tr" && !row.isEmpty && rows.count < 1000 { rows.append(row) }
                if tag == "table" { tables.append(rows); rows = [] }
            }
            if tag == "table" { tableDepth = max(0, tableDepth - 1) }
            if blocks.contains(tag) { lineBreak() }
        }
        tags.removeLast()
        buffer = ""
    }

    private func lineBreak() {
        if !text.isEmpty && text.last != "\n" { text += "\n" }
    }
}
