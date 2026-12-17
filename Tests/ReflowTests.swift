import Foundation
import CoreGraphics
import CoreText
import PDFKit

extension CoreTests {
    static func testReflow() throws {
        let path=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:path)}
        func line(_ value:String,_ top:CGFloat,_ size:CGFloat=12)->PrintLine {
            PrintLine(text:value,box:CGRect(x:0.1,y:top,width:0.8,height:0.025),size:size)
        }
        let title="Глава 4"
        var main=line("В 1984 году лицо нового жиль-",0.36)
        main.runs=[PrintRun(range:NSRange(location:2,length:4),italic:true,bold:true)]
        let pages=[
            [line("Сборник",0.03),line(title,0.2,20),line("4.1 Остров",0.27,16),main,line("1",0.95)],
            [line("Сборник",0.03),line("2",0.07),line("ца понравилось мне¹. В доме 12 комнат.",0.18),line("1 Так автор поясняет слово.",0.85,9)],
            [line("Сборник",0.03),line("Путь домой",0.22,18),line("Был кто-",0.33),line("то на борту[1].",0.36),line("1 Второе примечание",0.86,9),line("3",0.95)]
        ]
        var options=ReflowSettings()
        options.number=true
        let result=try PaperFlow.convert(pages,options)
        let text=result.map(\.plain).joined(separator:"\n")
        print("Reflow preview",text)
        precondition(text.contains("нового жильца") && text.contains("1984") && text.contains("12 комнат"),text)
        precondition(!text.contains("Сборник") && !text.contains("поясняет"),text)
        precondition(text.contains("5. Путь домой") && text.contains("4.1 Остров"),text)
        let url=try EPubWriter.write(result,title:"А & Б <море>",author:"Автор",center:true,folder:path,cover:nil)
        let bytes=try Data(contentsOf:url)
        var archive=try EPUBArchive(bytes)
        let mime=try archive.read("mimetype")
        precondition(bytes.u8prefix && mime==Data("application/epub+zip".utf8))
        let book=try BookText.decode(bytes,type:"epub")
        let spans=book.media.flow?.values.flatMap{$0} ?? []
        print("Round trip",book.title,book.author,spans)
        precondition(book.title=="А & Б <море>" && book.author=="Автор")
        precondition(spans.contains{$0.italic==true} && spans.contains{$0.bold==true})
        precondition(spans.contains{$0.level==2 && $0.centered} && spans.contains{$0.level==1 && $0.centered})
        precondition(spans.compactMap(\.note).count==2 && spans.contains{$0.note?.contains("Второе")==true})
        let joined=try PaperFlow.convert([[line("лицо нового жиль-",0.62)],[line("1 ца, 12 комнат и 1984 год.",0.08)]],options)
        precondition(joined.first?.plain=="лицо нового жильца, 12 комнат и 1984 год.")
        precondition(text.contains("кто-то"))
        var phrase=line("В 1984 году (https://example.com/news?id=20) жилец¹",0.30)
        phrase.runs=[PrintRun(range:(phrase.text as NSString).range(of:"жилец"),italic:true),
                     PrintRun(range:(phrase.text as NSString).range(of:"¹"),raised:true)]
        var continuation=line("продолжал читать книгу у окна.",0.35)
        continuation.box.origin.x=0.13
        let paper=[
            [line("А. Автор 57",0.02,10),line("Глава 4",0.16,18),phrase,continuation,
             line("1 Книжное пояснение (www.example.com).",0.84,9),line("57",0.94)],
            [line("А. Автор 58",0.02,10),line("Скачано с сайта библиотека.рф",0.18),line("2. Список",0.23),
             line("В доме было 12 комнат.",0.35),line("стр. 58 из 125",0.93)]
        ]
        let clean=try PaperFlow.convert(paper,ReflowSettings())
        let visible=clean.map(\.plain).joined(separator:"\n")
        precondition(visible=="Глава 4\nВ 1984 году жилец¹ продолжал читать книгу у окна.\n2. Список\nВ доме было 12 комнат.",visible)
        let markup=clean.map(\.markup).joined()
        precondition(markup.contains("<em>жилец</em><a epub:type=\"noteref\"") && !markup.contains("example.com"),markup)
        let cleaned=try EPubWriter.write(clean,title:"Книга",author:"Автор",center:true,folder:path,cover:nil)
        let decoded=try BookText.decode(Data(contentsOf:cleaned),type:"epub")
        let converted=decoded.media.flow?.values.flatMap{$0} ?? []
        precondition(converted.compactMap(\.note).count==1 && converted.contains{$0.note?.contains("Книжное пояснение.")==true})
        precondition(converted.contains{$0.italic==true} && !decoded.sections.joined().contains("example.com"))
        var keep=ReflowSettings()
        keep.removeWeb=false
        let retained=try PaperFlow.convert(paper,keep)
        precondition(retained.contains{$0.plain.contains("https://example.com")})
        print("Web cleanup, chapter and year preservation, italic ranges and tappable EPUB notes passed")
        options.notes=false;options.emphasis=false;options.headings=false
        let simple=try PaperFlow.convert(pages,options)
        precondition(simple.allSatisfy{$0.level==0 && $0.notes.isEmpty && !$0.markup.contains("<em>")})
        precondition(simple.contains{$0.plain.contains("поясняет")})
        print("PDF paragraphs, folios, repeated note numbers, headings, emphasis and EPUB import passed")
        try testNativePDF(path)
    }

    private static func testNativePDF(_ folder:URL)throws {
        let source=folder.appendingPathComponent("source.pdf")
        var rect=CGRect(x:0,y:0,width:500,height:720)
        guard let ctx=CGContext(source as CFURL,mediaBox:&rect,nil) else{throw BookError.invalid}
        ctx.beginPDFPage(nil)
        let font=CTFontCreateWithName("Helvetica" as CFString,15,nil)
        let string=NSAttributedString(string:"InkMind test page 1984",attributes:[.init(rawValue:kCTFontAttributeName as String):font])
        ctx.textPosition=CGPoint(x:38,y:610)
        CTLineDraw(CTLineCreateWithAttributedString(string),ctx)
        ctx.setFillColor(red:0.25,green:0.33,blue:0.5,alpha:1)
        ctx.fill(CGRect(x:40,y:180,width:310,height:270))
        ctx.endPDFPage()
        ctx.closePDF()
        let extract=try PDFExtraction(url:source,folder:folder)
        let options=ReflowSettings()
        let rows=try extract.page(0,settings:options)
        print("Extracted",rows.map(\.text),"images",extract.images)
        precondition(extract.scans==0 && rows.contains{$0.text.contains("1984")})
        precondition(extract.images>0)
        let blocks=try PaperFlow.convert([rows],options)
        let url=try EPubWriter.write(blocks,title:"Converted",author:"Test",center:true,folder:folder,cover:nil)
        let result=try BookText.decode(Data(contentsOf:url),type:"epub")
        precondition(result.sections.joined().contains("1984") && !result.images.isEmpty)
        print("PDFKit text + graphic -> EPUB -> InkMind passed")
    }
}

private extension Data {
    var u8prefix:Bool {
        count>58 && self[8]==0 && self[9]==0 && self[30..<38]==Data("mimetype".utf8)
    }
}
