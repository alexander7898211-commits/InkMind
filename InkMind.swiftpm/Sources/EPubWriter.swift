import Foundation

// Stream a ZIP32 archive with stored members. EPUB requires an uncompressed
// mimetype first, without a data descriptor or extra fields.
private struct BookZip {
    let stream:FileHandle
    var offset=0,files=0,expanded=0
    var directory=Data()
    mutating func add(_ name:String,_ text:String)throws{try add(name,Data(text.utf8))}
    mutating func add(_ name:String,_ data:Data)throws{
        try Task.checkCancellation()
        let path=Data(name.utf8)
        guard !data.isEmpty,files<9999,path.count<4096,data.count<=10*1024*1024,
              expanded+data.count<=32*1024*1024 else{throw BookError.tooLarge}
        var record=Data()
        record.short(20);record.short(0);record.short(0)
        record.short(0);record.short(33)
        record.word(Int(EPUBArchive.checksum(data)))
        record.word(data.count);record.word(data.count)
        record.short(path.count);record.short(0)
        var header=Data()
        header.word(0x04034b50);header.append(record);header.append(path)
        directory.word(0x02014b50);directory.short(20);directory.append(record)
        directory.short(0);directory.short(0);directory.short(0);directory.word(0)
        directory.word(offset);directory.append(path)
        try stream.write(contentsOf:header)
        try stream.write(contentsOf:data)
        offset+=header.count+data.count
        expanded+=data.count;files+=1
    }
    func finish()throws{
        var end=Data()
        end.word(0x06054b50);end.short(0);end.short(0)
        end.short(files);end.short(files);end.word(directory.count);end.word(offset);end.short(0)
        try stream.write(contentsOf:directory)
        try stream.write(contentsOf:end)
    }
}
private extension Data {
    mutating func short(_ value:Int){
        append(UInt8(truncatingIfNeeded:value));append(UInt8(truncatingIfNeeded:value>>8))
    }
    mutating func word(_ value:Int){short(value);short(value>>16)}
}

enum EPubWriter {
    static func write(_ blocks:[ReflowBlock],title:String,author:String,center:Bool,
                      folder:URL,cover:Data?,genre:String? = nil) throws ->URL {
        guard !blocks.isEmpty else {throw BookError.noText}
        let url=folder.appendingPathComponent("InkMind.epub")
        try Data().write(to:url,options:.atomic)
        let file=try FileHandle(forWritingTo:url)
        defer {try? file.close()}
        var zip=BookZip(stream:file)
        try zip.add("mimetype","application/epub+zip")
        try zip.add("META-INF/container.xml",#"<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#)
        let title=PaperFlow.xml(title.isEmpty ? "Книга":title)
        let author=PaperFlow.xml(author)
        let subject=genre.map { "<dc:subject>\(PaperFlow.xml($0))</dc:subject>" } ?? ""
        let id="urn:uuid:"+UUID().uuidString
        let date=ISO8601DateFormatter().string(from:Date())
        let html=#"<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="ru"><head>"#
        var manifest=#"<item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>"#
        var spine="",nav="",part=0,h=0
        if let cover,!cover.isEmpty {
            try zip.add("cover.jpg",cover)
            manifest+=#"<item id="cover" href="cover.jpg" properties="cover-image" media-type="image/jpeg"/>"#
        }
        var index=0,images=0
        while index<blocks.count {
            part+=1
            let name="part\(part)"
            var body="",notes=[String:String]()
            let caption=blocks[index].level>0 ? PaperFlow.xml(blocks[index].plain):title
            repeat {
                let b=blocks[index]
                index+=1
                if let picture=b.illustration {
                    images+=1
                    try zip.add(picture,Data(contentsOf:folder.appendingPathComponent(picture)))
                    manifest+="<item id=\"img\(images)\" href=\"\(picture)\" media-type=\"image/jpeg\"/>"
                    body+=b.markup
                } else if b.level>0 {
                    h+=1
                    let tag=b.level==1 ? "h1":"h2"
                    let style=center ? " class=\"center\" style=\"text-align:center\"":""
                    body+="<\(tag) id=\"h\(h)\"\(style)>\(b.markup)</\(tag)>"
                    nav+="<li><a href=\"\(name).xhtml#h\(h)\">\(PaperFlow.xml(b.plain))</a></li>"
                } else {body+="<p>\(b.markup)</p>"}
                notes.merge(b.notes,uniquingKeysWith:{a,_ in a})
            } while index<blocks.count && blocks[index].level != 1 && body.utf8.count<48000
            for key in notes.keys.sorted() {
                let content=PaperFlow.xml(notes[key] ?? "")
                body+="<aside id=\"\(key)\" epub:type=\"footnote\">\(content)</aside>"
            }
            try zip.add(name+".xhtml",html+"<title>\(caption)</title></head><body data-inkmind=\"flow1\">"+body+"</body></html>")
            manifest+="<item id=\"\(name)\" href=\"\(name).xhtml\" media-type=\"application/xhtml+xml\"/>"
            spine+="<itemref idref=\"\(name)\"/>"
        }
        if nav.isEmpty {nav="<li><a href=\"part1.xhtml\">\(title)</a></li>"}
        try zip.add("nav.xhtml",html+"<title>Оглавление</title></head><body><nav epub:type=\"toc\"><ol>"+nav+"</ol></nav></body></html>")
        try zip.add("book.opf","""
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="uid">\(id)</dc:identifier><dc:title>\(title)</dc:title>
        <dc:creator>\(author)</dc:creator><dc:language>ru</dc:language>\(subject)
        <meta property="dcterms:modified">\(date)</meta></metadata>
        <manifest>\(manifest)</manifest><spine>\(spine)</spine></package>
        """)
        try zip.finish()
        return url
    }
}
