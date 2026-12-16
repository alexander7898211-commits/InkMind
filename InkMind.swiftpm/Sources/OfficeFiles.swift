import Foundation

// Only read textual OOXML parts. Never execute macros, formulas or external links.
final class OfficeFiles: NSObject, XMLParserDelegate {
    static let images: Set<String> = ["png","jpg","jpeg","heic","heif","tif","tiff","bmp","webp","gif"]
    static let previews: Set<String> = ["doc","xls","ppt","pages","numbers","key"]
    static let supported: Set<String> = images.union(previews).union(["docx","xlsx","pptx","odt","rtf","txt","md","markdown","html","htm","csv","tsv","fb2","epub","pdf","log"])
    private var data = ""
    private var strings = [String]()
    private var cellType = "", column = 0, current = 0, cell = "", value = ""
    private var text = false, number = false, inString = false
    private var remaining = 10_000_000
    private var tabs = [String]()
    private var ids = [String]()
    private var refs = [String:String]()
    private var odt = false
    private var depth = 0

    static func decode(_ source: Data, type: String) throws -> BookText {
        if ["epub","fb2","txt"].contains(type) { return try BookText.decode(source,type:type) }
        var book = BookText()
        if ["csv","tsv","md","markdown","log","htm","html"].contains(type) {
            var raw = String(data:source,encoding:.utf8) ?? String(data:source,encoding:.windowsCP1251) ?? ""
            if type == "htm" || type == "html" {
                raw = plain(raw)
            }
            if type == "csv" || type == "tsv" {
                let first = raw.prefix(2048)
                let sep: Character = type == "tsv" ? "\t" : (first.filter{$0 == ";"}.count > first.filter{$0 == ","}.count ? ";" : ",")
                let rows = delimited(raw, separator:sep)
                if !rows.isEmpty { book.media.tables = [rows]; raw = "⟦Таблица 1⟧\n" + raw }
            }
            try book.append(raw)
        } else {
            var zip = try EPUBArchive(source)
            let xml = OfficeFiles()
            switch type {
            case "docx":
                try xml.parse(zip.read("word/document.xml"))
                try book.append(xml.data)
            case "odt":
                xml.odt = true
                try xml.parse(zip.read("content.xml"))
                try book.append(xml.data)
            case "pptx":
                let names = zip.paths.filter { $0.range(of:#"^ppt/slides/slide[0-9]+\.xml$"#,options:.regularExpression) != nil }
                    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                for (n,name) in names.enumerated() {
                    try xml.parse(zip.read(name))
                    let title = "Слайд \(n+1)"
                    book.media.headings.append(title)
                    try book.append(title + "\n" + xml.data)
                }
            case "xlsx":
                if zip.paths.contains("xl/sharedStrings.xml") { try xml.parse(zip.read("xl/sharedStrings.xml")) }
                if zip.paths.contains("xl/workbook.xml") { try xml.parse(zip.read("xl/workbook.xml")) }
                if zip.paths.contains("xl/_rels/workbook.xml.rels") { try xml.parse(zip.read("xl/_rels/workbook.xml.rels")) }
                var sheets = xml.ids.compactMap { xml.refs[$0] }.filter { zip.paths.contains($0) }
                if sheets.isEmpty {
                    sheets = zip.paths.filter { $0.range(of:#"^xl/worksheets/sheet[0-9]+\.xml$"#,options:.regularExpression) != nil }
                        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                }
                for (i,sheet) in sheets.enumerated() {
                    try xml.parse(zip.read(sheet))
                    let title = xml.tabs.indices.contains(i) ? xml.tabs[i] : "Лист \(i+1)"
                    let rows = delimited(xml.data,separator:"\t")
                    guard !rows.isEmpty else { continue }
                    book.media.headings.append(title)
                    book.media.tables.append(rows)
                    try book.append(title + "\n⟦Таблица \(book.media.tables.count)⟧\n" + xml.data)
                }
            default: throw BookError.unsupported
            }
        }
        guard !book.sections.isEmpty else { throw BookError.noText }
        return book
    }

    private func parse(_ bytes: Data) throws {
        data = ""; current = 0; depth = 0
        guard !bytes.contains(Data("<!DOCTYPE".utf8)) else { throw BookError.invalid }
        let parser = XMLParser(data:bytes)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), remaining >= 0 else { throw BookError.invalid }
    }
    private func append(_ s:String,_ parser:XMLParser) {
        remaining -= s.utf8.count
        if remaining < 0 { parser.abortParsing() } else { data += s }
    }
    func parser(_ p:XMLParser,didStartElement elementName:String,namespaceURI:String?,qualifiedName:String?,attributes a:[String:String]) {
        let tag = String(elementName.split(separator:":").last ?? "")
        switch tag {
        case "Relationship":
            if let id = a["Id"], let dest = a["Target"], a["TargetMode"] != "External", dest.contains("worksheets/") {
                refs[id] = dest.hasPrefix("/") ? String(dest.dropFirst()) : "xl/"+dest
            }
        case "sheet": tabs.append(a["name"] ?? "Лист"); ids.append(a["r:id"] ?? "")
        case "si": inString = true; value = ""
        case "t": text = true
        case "p","h": if odt { depth += 1 }
        case "br","line-break": append("\n",p)
        case "tab": append("\t",p)
        case "c":
            cell = ""; cellType = a["t"] ?? ""; column = 0
            for b in (a["r"] ?? "").uppercased().utf8.prefix(3) {
                guard (65...90).contains(b) else { break }
                column = column * 26 + Int(b) - 64
            }
            column = min(256,max(current+1,column))
        case "v": number = true
        default: break
        }
    }
    func parser(_ p:XMLParser,foundCharacters s:String) {
        guard remaining >= 0 else { p.abortParsing(); return }
        if inString && text { value += s; remaining -= s.utf8.count }
        else if number || (text && cellType == "inlineStr") { cell += s; remaining -= s.utf8.count }
        else if text || depth > 0 { append(s,p) }
    }
    func parser(_ p:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName:String?) {
        switch elementName.split(separator:":").last {
        case "p","h":
            if odt { depth = max(0,depth-1) }
            append("\n",p)
        case "t": text = false
        case "si": strings.append(value); inString = false
        case "v": number = false
        case "c":
            if cellType == "s",let i=Int(cell),strings.indices.contains(i) { cell = strings[i] }
            append(String(repeating:"\t",count:max(0,column-max(1,current))) + cell.replacingOccurrences(of:"\n",with:" "),p)
            current = column; cellType = ""
        case "row": current = 0; append("\n",p)
        default: break
        }
    }
    static func plain(_ html:String) -> String {
        var s = html.replacingOccurrences(of:#"(?is)<(script|style|head|noscript)\b[^>]*>.*?</\1\s*>"#,with:"",options:.regularExpression)
        s = s.replacingOccurrences(of:#"(?i)</?(p|br|div|h[1-6]|li|tr)\b[^>]*>"#,with:"\n",options:.regularExpression)
        s = s.replacingOccurrences(of:"<[^>]*>",with:"",options:.regularExpression)
        for (a,b) in [("&nbsp;"," "),("&quot;","\""),("&#39;","'"),("&lt;","<"),("&gt;",">"),("&amp;","&")] {
            s = s.replacingOccurrences(of:a,with:b)
        }
        return s.replacingOccurrences(of:"\n{3,}",with:"\n\n",options:.regularExpression)
    }
    static func delimited(_ s:String,separator:Character) -> [[String]] {
        var result = [[String]](), row = [String](), field = "", quoted = false, escaped = false, total = 0
        for c in s {
            if total >= 30000 || result.count >= 2000 { break }
            if c == "\"" && separator == "," || c == "\"" && separator == ";" {
                if escaped { field.append(c); escaped = false; quoted = true }
                else { escaped = quoted; quoted.toggle() }
                continue
            }
            escaped = false
            if !quoted && (c.isNewline || c == separator) {
                if row.count < 128 { row.append(field); total += 1 }
                field = ""
                if c.isNewline { result.append(row); row = [] }
            } else if field.utf8.count < 4096 { field.append(c) }
        }
        if !row.isEmpty || !field.isEmpty { row.append(field); result.append(row) }
        return result
    }
}
