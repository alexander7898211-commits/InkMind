import Foundation

struct ReflowSettings:Equatable {
    var headings=true,center=true,number=false
    var clean=true,removeWeb=true,hyphens=true,emphasis=true,notes=true,pictures=true
    var ocr=0 // automatic, all pages, embedded text only
}

struct PrintRun {
    var range:NSRange
    var italic=false,bold=false,raised=false
}

struct PrintLine {
    var text:String
    var box:CGRect // unit coordinates, top left origin
    var size:CGFloat
    var runs=[PrintRun]()
    var picture:String?
    var outline=0
    var edge:Bool {box.maxY<0.14 || box.minY>0.86}
    var key:String {
        text.lowercased().filter{!$0.isNumber && !$0.isWhitespace}
    }
    var isSmallTitle:Bool {
        !text.isEmpty && text.count<115 && !(text.last.map{",;.-‐\u{ad}".contains($0)} ?? false)
    }
}

struct ReflowBlock {
    var plain:String
    var markup:String
    var level=0
    var notes=[String:String]()
    var illustration:String?
}

enum PaperFlow {
    private static let chapter=try! NSRegularExpression(pattern:#"^(?:глава|часть|раздел|книга|пролог|эпилог|введение|заключение|chapter|part|предисловие)(?:\s|[.:]|$)"#,options:.caseInsensitive)
    private static let sub=try! NSRegularExpression(pattern:#"^(?:подглава\b|подраздел\b|§|section\b|\d{1,3}(?:\.\d{1,3})+\.?(?:\s|$))"#,options:.caseInsensitive)
    private static let numbered=try! NSRegularExpression(pattern:#"^(?:(?:глава|часть|раздел|книга|chapter|part|подглава|подраздел|§)\s*)?(?:\d+|[IVXLCDM]+)(?:\s|[.)—:]|$)"#,options:.caseInsensitive)
    private static let pageNumber=try! NSRegularExpression(pattern:#"^(?:(?:стр(?:аница)?|page|с)\.?\s*)?[-–—•|]?\s*(\d{1,4})(?:\s*(?:из|of|/)\s*\d{1,5})?\s*[-–—•|]?$"#,options:.caseInsensitive)
    private static let prefixFolio=try! NSRegularExpression(pattern:#"^(\d{1,4})\s+(?=\p{Ll})"#)
    private static let listItem=try! NSRegularExpression(pattern:#"^(?:\d{1,3}[.)]|[•‣])\s+\S"#)
    private static let noteLabel=try! NSRegularExpression(pattern:#"^\[?([0-9¹²³⁰⁴⁵⁶⁷⁸⁹]{1,3})[\].)]?\s+(.+)$"#)
    private static let marker=try! NSRegularExpression(pattern:#"(?<!\d)(?:\[\d{1,3}\]|[¹²³⁰⁴⁵⁶⁷⁸⁹]{1,3}|\d{1,3})(?!\d)"#)
    private static func match(_ re:NSRegularExpression,_ s:String)->NSTextCheckingResult? {
        re.firstMatch(in:s,range:NSRange(location:0,length:s.utf16.count))
    }
    private static func digits(_ s:String)->String {
        s.compactMap{$0.wholeNumberValue}.map(String.init).joined()
    }
    static func xml(_ s:String)->String {
        var clean=""
        for u in s.unicodeScalars where u.value==9 || u.value==10 || u.value==13 ||
            (u.value>=32 && u.value != 65534 && u.value != 65535) {clean.unicodeScalars.append(u)}
        return clean.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
            .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
    }
    // TextKit formatting and note anchors use UTF-16 offsets. Map both ends of each
    // styled interval through every deletion, including an address inside the run.
    private static func delete(_ range:NSRange,from row:inout PrintLine) {
        let end=NSMaxRange(range)
        func shift(_ i:Int)->Int {i-min(range.length,max(0,i-range.location))}
        row.runs=row.runs.compactMap{ run in
            var adjusted=run
            let a=shift(run.range.location),b=shift(NSMaxRange(run.range))
            guard b>a else{return nil}
            adjusted.range=NSRange(location:a,length:b-a)
            return adjusted
        }
        let source=row.text as NSString
        row.text=source.substring(to:range.location)+source.substring(from:end)
    }

    private static let web=try! NSRegularExpression(
        pattern:#"(?i)(?<![\p{L}\d_@])(?:(?:https?|ftp)://|www\.)[^\s<>\[\]{}«»“”"()¹²³⁰⁴⁵⁶⁷⁸⁹]+|(?<![\p{L}\d_@-])(?:[\p{L}\d-]{1,63}\.){1,8}(?:ru|рф|su|com|net|org|io|info|edu|gov|me|biz|ua|by|kz|de|uk|fr|online|site|books|club|app|cc|to)(?![\p{L}\d_@-])(?:[/?#][^\s<>\[\]{}«»“”"()¹²³⁰⁴⁵⁶⁷⁸⁹]*)?"#)
    private static let credit=try! NSRegularExpression(
        pattern:#"(?i)^(?:(?:книга|файл|текст)\s+)?(?:скачан[ао]?|взят[ао]?|получен[ао]?|скачать(?:\s+книгу)?|источник|сайт|электронная библиотека|downloaded from)(?:\s+(?:на|с|из|бесплатно|сайте?|сайта|библиотеки|в сети))*\s*[:.—-]?$"#)
    private static func cleanWeb(_ input:PrintLine)->PrintLine? {
        guard input.picture == nil,input.text.contains(".") || input.text.contains("://") else{return input}
        let hits=web.matches(in:input.text,range:NSRange(location:0,length:input.text.utf16.count))
        guard !hits.isEmpty else{return input}
        var row=input
        for hit in hits.reversed() {
            let s=row.text as NSString
            var a=hit.range.location,b=NSMaxRange(hit.range)
            if let raised=row.runs.first(where:{$0.raised && $0.range.location>a && NSMaxRange($0.range)==b}),
               s.substring(with:raised.range).allSatisfy({$0.isNumber}) { b=raised.range.location }
            while b>a,let u=UnicodeScalar(s.character(at:b-1)), ".,!?;:…".unicodeScalars.contains(u) { b-=1 }
            if a>0,b<s.length {
                let bracket=s.substring(with:NSRange(location:a-1,length:1))+s.substring(with:NSRange(location:b,length:1))
                if ["()","[]","<>","«»","“”","\"\""].contains(bracket){a-=1;b+=1}
            }
            if b==s.length || (b<s.length && (UnicodeScalar(s.character(at:b)).map{
                CharacterSet.whitespaces.contains($0) || ".,!?;:…¹²³⁰⁴⁵⁶⁷⁸⁹".unicodeScalars.contains($0)
            } ?? false)) {
                while a>0,let u=UnicodeScalar(s.character(at:a-1)),CharacterSet.whitespaces.contains(u){a-=1}
            }
            if a==0 {
                while b<s.length,let u=UnicodeScalar(s.character(at:b)),CharacterSet.whitespaces.contains(u){b+=1}
            }
            delete(NSRange(location:a,length:b-a),from:&row)
        }
        guard row.text.contains(where:{$0.isLetter || $0.isNumber}),match(credit,row.text)==nil else{return nil}
        return row
    }

    private static func title(_ line:PrintLine,_ body:CGFloat)->Int {
        guard line.text.count<150 else{return 0}
        if match(sub,line.text) != nil {return 2}
        if match(chapter,line.text) != nil && line.text.count<100 {return 1}
        if line.outline>0 {return line.outline}
        let center=abs(line.box.midX-0.5)<0.06
        guard line.isSmallTitle else{return 0}
        if line.size>body*1.35 || (center && line.size>body*1.18) {return 1}
        let boldUnits=line.runs.reduce(0){$0+($1.bold ? $1.range.length:0)}
        if line.size>body*1.13 || (center && boldUnits*4>=line.text.utf16.count*3) {return 2}
        if center && line.text.count<9 && match(numbered,line.text) != nil {return 1}
        return 0
    }
    private struct Note {
        var text:String
        var rows:Set<Int>
    }
    private static func definitions(_ lines:[PrintLine],body:CGFloat)->[String:Note] {
        var found=[String:Note](),active:String?
        for (i,line) in lines.enumerated() where line.box.minY>0.57 && line.picture==nil {
            if let m=match(noteLabel,line.text),line.size<body*0.94 || line.text.hasPrefix("[") || line.box.minY>0.82 {
                let key=digits((line.text as NSString).substring(with:m.range(at:1)))
                active=key
                found[key]=Note(text:(line.text as NSString).substring(with:m.range(at:2)),rows:[i])
            } else if let id=active,line.size<body*0.95,i>0,
                      line.box.minY-lines[i-1].box.maxY<line.box.height*1.7 {
                found[id]?.text+=" "+line.text
                found[id]?.rows.insert(i)
            } else {active=nil}
        }
        return found
    }
    private static func references(_ line:PrintLine,_ notes:[String:Note],_ body:CGFloat)->[(NSRange,String)] {
        guard !notes.isEmpty else{return []}
        let s=line.text as NSString
        return marker.matches(in:line.text,range:NSRange(location:0,length:s.length)).compactMap{hit in
            let part=s.substring(with:hit.range),id=digits(part)
            guard notes[id] != nil else{return nil}
            let raised=line.runs.contains{$0.raised && NSIntersectionRange($0.range,hit.range).length>0}
            let attached=hit.range.location>0 && s.substring(to:hit.range.location).last?.isLetter==true
            guard raised || part != id || (attached && line.size>=body*0.9) else{return nil}
            return (hit.range,id)
        }
    }

    private static func render(_ line:PrintLine,_ links:[(NSRange,String)],_ page:Int,
                               _ notes:[String:Note],_ emphasis:Bool)->ReflowBlock {
        let s=line.text as NSString
        var block=ReflowBlock(plain:line.text,markup:"")
        let runs=emphasis ? line.runs:[]
        if links.isEmpty && runs.isEmpty {block.markup=xml(line.text);return block}
        var cuts=Set([0,s.length])
        for r in runs {cuts.insert(r.range.location);cuts.insert(NSMaxRange(r.range))}
        for (r,_) in links {cuts.insert(r.location);cuts.insert(NSMaxRange(r))}
        var at=0
        for end in cuts.sorted() where end>at && end<=s.length {
            if let (range,key)=links.first(where:{$0.0.location==at}),let n=notes[key] {
                let id="fn-\(page)-\(key)"
                block.notes[id]=key+". "+n.text
                block.markup+="<a epub:type=\"noteref\" href=\"#\(id)\"><sup>\(key)</sup></a>"
                at=NSMaxRange(range)
                continue
            }
            var part=xml(s.substring(with:NSRange(location:at,length:end-at)))
            if let run=runs.first(where:{NSLocationInRange(at,$0.range)}) {
                if run.italic {part="<em>"+part+"</em>"}
                if run.bold {part="<strong>"+part+"</strong>"}
            }
            block.markup+=part;at=end
        }
        return block
    }
    private static func joinHyphen(_ last:String,_ next:String)->Bool {
        guard let c=last.last,"-‐\u{ad}".contains(c),next.first?.isLowercase==true else{return false}
        let left=String(last.dropLast().reversed().prefix(while:{$0.isLetter}).reversed()).lowercased()
        let right=next.prefix(while:{$0.isLetter}).lowercased()
        return !left.isEmpty && !["кто","что","кое","из","по","всё","все","во","северо","юго"].contains(left)
            && !["то","либо","нибудь","таки","ка"].contains(right)
    }

    static func convert(_ input:[[PrintLine]],_ settings:ReflowSettings) throws -> [ReflowBlock] {
        let pages=try input.map{lines -> [PrintLine] in
            try Task.checkCancellation()
            return settings.removeWeb ? lines.compactMap(cleanWeb):lines
        }
        let sizes=pages.flatMap{$0.filter{$0.picture==nil && $0.size>0}.map(\.size)}.sorted()
        let body=sizes.isEmpty ? 12:sizes[sizes.count/2]
        var repeats=[String:Int](),folios=[Int:Int]()
        if settings.clean {
            for (p,lines) in pages.enumerated() {
                let edge=lines.filter{$0.edge && $0.picture==nil && $0.outline==0 && $0.size<=body*1.1}
                for key in Set(edge.map(\.key)) where key.count>=3 {repeats[key,default:0]+=1}
                for line in edge {
                    if let m=match(pageNumber,line.text),let n=Int((line.text as NSString).substring(with:m.range(at:1))){
                        folios[n-p,default:0]+=1
                    }
                }
            }
        }
        var output=[ReflowBlock](),last:PrintLine?,chapterNo=0,subNo=0
        for (page,original) in pages.enumerated(){
            try Task.checkCancellation()
            var lines=original.filter{row in
                guard settings.clean,row.edge,row.picture==nil,row.outline==0 else{return true}
                if let m=match(pageNumber,row.text),let n=Int((row.text as NSString).substring(with:m.range(at:1))){
                    let sequence=folios[n-page,default:0]>=2 || abs(n-page-1)<=1
                    let decorated=row.text.contains(where:{!$0.isNumber && !$0.isWhitespace})
                    let likelyFolio=(row.box.minY>0.90 || row.box.maxY<0.08) && n<1000
                    if (sequence || decorated || likelyFolio) && row.size<=body*1.1 && original.count>1 {return false}
                }
                let occurrences=repeats[row.key,default:0]
                guard occurrences>=2,row.text.count<=100,row.size<=body*1.1,
                      match(noteLabel,row.text)==nil || row.box.maxY<0.14 else{return true}
                if match(chapter,row.text) != nil || match(sub,row.text) != nil {
                    return occurrences<3 || row.size>=body
                }
                return occurrences<3 && !(row.size<body*0.98 || row.box.maxY<0.08 || row.box.minY>0.92)
            }
            // Some OCR engines attach the folio to the second half of a split word.
            if settings.clean,settings.hyphens,let last,let ch=last.text.last,"-‐\u{ad}".contains(ch),
               let first=lines.first,first.box.minY<0.24,first.picture==nil,
               let m=match(prefixFolio,first.text),let n=Int((first.text as NSString).substring(with:m.range(at:1))),
               (abs(n-page-1)<=1 || folios[n-page,default:0]>=2 || (n<1000 && first.box.minY<0.15)) {
                delete(m.range,from:&lines[0])
            }
            let notes=settings.notes ? definitions(lines,body:body):[:]
            let anchors=lines.map{references($0,notes,body)}
            var excluded=Set<Int>()
            for (i,refs) in anchors.enumerated(){
                for (_,id) in refs {
                    if let note=notes[id],i<(note.rows.min() ?? 0){excluded.formUnion(note.rows)}
                }
            }
            let normal=lines.indices.compactMap{n -> PrintLine? in
                let row=lines[n]
                return !excluded.contains(n) && row.picture==nil && row.text.count>23 && row.size<=body*1.12 ? row:nil
            }
            let spacing=zip(normal,normal.dropFirst()).compactMap{previous,next -> CGFloat? in
                let h=max(previous.box.height,next.box.height)
                let gap=next.box.minY-previous.box.maxY
                return h>0 && gap>=0 && gap<h*1.65 ? gap/h:nil
            }.sorted()
            let breakGap:CGFloat=spacing.count>=3 ? max(0.68,spacing[(spacing.count-1)/2]+0.38):0.68
            let left=normal.map(\.box.minX).min() ?? 0
            let right=normal.map(\.box.maxX).max() ?? 1
            var start=true
            for (i,row) in lines.enumerated() where !excluded.contains(i){
                if let name=row.picture {
                    output.append(ReflowBlock(plain:"⟦Иллюстрация⟧",markup:"<p><img alt=\"Иллюстрация\" src=\"\(name)\" style=\"max-width:100%;height:auto\"/></p>",illustration:name))
                    last=nil;continue
                }
                guard !row.text.isEmpty else{continue}
                let links=anchors[i].filter{pair in
                    guard let def=notes[pair.1] else{return false}
                    return def.rows.isSubset(of:excluded) && i<(def.rows.min() ?? 0)
                }
                var part=render(row,links,page+1,notes,settings.emphasis)
                let level=settings.headings ? title(row,body):0
                if level>0 {
                    part.level=level
                    if level==1 {chapterNo+=1;subNo=0} else {subNo+=1}
                    if settings.number {
                        if let m=match(numbered,row.text) {
                            let digits=(row.text as NSString).substring(with:m.range).filter{$0.isNumber}
                            if let n=Int(digits),level==1,n<100000 {chapterNo=n}
                        } else {
                            let prefix=level==1 ? "\(chapterNo). " : "\(max(1,chapterNo)).\(subNo). "
                            part.plain=prefix+part.plain;part.markup=prefix+part.markup
                        }
                    }
                    output.append(part);last=nil;start=false;continue
                }
                if let previous=last,!output.isEmpty {
                    let join=settings.hyphens && joinHyphen(previous.text,row.text)
                    let continues=row.text.first?.isLowercase==true
                    let indent=row.box.minX-left>0.019 && normal.count>1 && !continues
                    let gap=row.box.minY-previous.box.maxY
                    let short=previous.box.maxX<right-0.085 && normal.count>1
                    let end=previous.text.last.map{".!?:…»".contains($0)} ?? false
                    let dialogue=row.text.hasPrefix("—") || row.text.hasPrefix("– ")
                    let newPara=dialogue || indent || match(listItem,row.text) != nil || (start ? end && row.text.first?.isUppercase==true :
                        ((gap>max(row.box.height,previous.box.height)*breakGap && !continues) || (short && end)))
                    let compound=previous.text.last=="-" && row.text.first?.isLowercase==true
                    if join || compound || (!newPara && (output.last?.plain.utf16.count ?? 0)<6500) {
                        let j=output.count-1
                        if join {
                            output[j].plain.removeLast()
                            if let k=output[j].markup.lastIndex(where:{"-‐\u{ad}".contains($0)}) {
                                output[j].markup.remove(at:k)
                            }
                        } else if !compound && !(row.text.first.map{".,;:!?»)]".contains($0)} ?? false) {
                            output[j].plain+=" ";output[j].markup+=" "
                        }
                        output[j].plain+=part.plain;output[j].markup+=part.markup
                        output[j].notes.merge(part.notes,uniquingKeysWith:{a,_ in a})
                    } else {output.append(part)}
                }else{output.append(part)}
                last=row;start=false
            }
        }
        guard !output.isEmpty else{throw BookError.noText}
        return output
    }
}
