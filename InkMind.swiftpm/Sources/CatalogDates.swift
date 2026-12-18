import Foundation

// Read the public catalogue as inert HTML. Only edition IDs and known file types form URLs.
enum CatalogDates {
    private static func captures(_ pattern:String, _ source:String, limit:Int = 1) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern:pattern,options:[.caseInsensitive]) else { return [] }
        let text = source as NSString
        var rows = [[String]]()
        regex.enumerateMatches(in:source,range:NSRange(location:0,length:text.length)) { match,_,stop in
            guard let match else { return }
            rows.append((1..<match.numberOfRanges).map { index in
                let range = match.range(at:index)
                return range.location == NSNotFound ? "" : text.substring(with:range)
            })
            if rows.count >= limit { stop.pointee = true }
        }
        return rows
    }

    private static func first(_ pattern:String, _ source:String) -> String {
        captures(pattern,source).first?.first ?? ""
    }

    static func day(_ value:String) -> String? {
        let parts = value.split(separator:".").compactMap { Int($0) }
        guard parts.count == 3, (1900...2200).contains(parts[2]), (1...12).contains(parts[1]) else { return nil }
        let leap = parts[2] % 4 == 0 && (parts[2] % 100 != 0 || parts[2] % 400 == 0)
        let days = [31,leap ? 29 : 28,31,30,31,30,31,31,30,31,30,31]
        guard (1...days[parts[1]-1]).contains(parts[0]) else { return nil }
        return String(format:"%04d-%02d-%02d",parts[2],parts[1],parts[0])
    }

    static func genres(_ html:String, group:String? = nil) throws -> OPDSPage {
        var result = OPDSPage()
        let tokens = captures(#"<h3>\s*([^<]{1,180})</h3>|<a href=["']/g/([a-z0-9_-]{1,80})["']>([^<]{1,280})</a>\s*\([^)]{1,100}\)\s*-\s*(\d+)"#,html,limit:800)
        var selected = false
        var known = Set<String>()
        for token in tokens {
            if !token[0].isEmpty {
                let name = Flibusta.annotation(token[0])
                guard let group else {
                    if !name.isEmpty, known.insert(name).inserted {
                        result.sections.append(OPDSSection(title:name,count:"",url:Flibusta.group(name)))
                    }
                    continue
                }
                selected = Flibusta.normalized(name) == Flibusta.normalized(group)
                if selected { result.title = name }
            } else if selected, known.insert(token[1]).inserted {
                let url = Flibusta.base.appendingPathComponent("g/"+token[1])
                result.sections.append(OPDSSection(title:Flibusta.annotation(token[2]),count:token[3],url:url))
            }
        }
        guard !result.sections.isEmpty else { throw OPDSFailure.badFeed }
        return result
    }

    static func books(_ html:String, from url:URL) throws -> OPDSPage {
        var result = OPDSPage()
        result.title = Flibusta.annotation(first(#"<h1 class=["']title["']>([^<]{1,280})</h1>"#,html))
        guard !result.title.isEmpty else { throw OPDSFailure.badFeed }
        let main = String(html.components(separatedBy:"<div class=\"item-list\"").first ?? html)
        let pattern = #"<h4>\s*(\d{2}\.\d{2}\.\d{4})\s*</h4>|<h5>([^\n]{1,1500}?)</h5>|<a href=["']/b/(\d{1,12})["']>([^<]{1,800})</a>\s*<br\s*/?>"#
        var date:String?, author = ""
        var known = Set<String>()
        for token in captures(pattern,main,limit:400) {
            if !token[0].isEmpty { date = day(token[0]); author = "" }
            else if !token[1].isEmpty { author = String(Flibusta.annotation(token[1]).prefix(240)) }
            else if let date, known.insert(token[2]).inserted {
                let title = String(Flibusta.annotation(token[3]).prefix(350))
                result.books.append(OPDSBook(id:token[2],title:title,author:author,genre:result.title,
                    year:"",language:"",blurb:"",cover:nil,links:[:],addedDay:date,needsDetails:true))
            }
        }
        let current = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name == "page"})?.value
        if let page = Int(current ?? "0"), (0..<100_000).contains(page) {
            let code = first("<a [^>]{0,300}href=[\"']/g/([a-z0-9_-]+)\\?page=\(page+1)[\"']",html)
            if !code.isEmpty, code == url.lastPathComponent || Flibusta.validID(url.lastPathComponent) {
                result.next = Flibusta.base.appendingPathComponent("g/"+code)
                    .appending(queryItems:[URLQueryItem(name:"page",value:String(page+1))])
            }
        }
        guard !result.books.isEmpty else { throw OPDSFailure.badFeed }
        return result
    }

    static func formats(_ html:String, id:String) -> [OPDSFormat:URL] {
        guard Flibusta.validID(id) else { return [:] }
        let pattern = #"<a\b[^>]{0,180}?\bhref\s*=\s*["']/b/"# + id +
            #"/(download|fb2|epub|mobi|txt|rtf|pdf|djvu|docx|html)["'][^>]{0,200}>([^<]{1,100})</a>"#
        var links = [OPDSFormat:URL]()
        for fields in captures(pattern,html,limit:24) {
            let suffix = fields[0].lowercased()
            let code = suffix == "download" ?
                first(#"\b(epub|fb2|pdf|rtf|txt|djvu|mobi|docx|html)\b"#,fields[1]).lowercased() : suffix
            guard let format = OPDSFormat(rawValue:code) else { continue }
            links[format] = Flibusta.base.appendingPathComponent("b/\(id)/"+suffix)
        }
        return links
    }

    static func editionMarker(_ html:String, id:String) -> Range<String.Index>? {
        guard Flibusta.validID(id),
              let marker = html.range(of:#"\bvar\s+bookId\s*=\s*[0-9]{1,12}\b"#,options:.regularExpression),
              first(#"=\s*([0-9]+)"#,String(html[marker])) == id else { return nil }
        return marker
    }

    static func details(_ html:String, for item:OPDSBook) throws -> OPDSBook {
        guard let marker = editionMarker(html,id:item.id) else { throw OPDSFailure.badFeed }
        let panel = html[marker.upperBound...]
        let end = panel.range(of:#"(?i)<hr\b|\bid=['"](?:sidebar-right|newann)['"]"#,options:.regularExpression)
        let main = String(panel[..<(end?.lowerBound ?? panel.endIndex)])
        let header = main.range(of:#"(?i)<h2\b[^>]{0,150}>\s*Аннотация\s*</h2>"#,options:.regularExpression)
        let meta = String(main[..<(header?.lowerBound ?? main.endIndex)])
        let links = formats(meta,id:item.id)
        let image = first(#"<img\b[^>]{0,180}\bsrc=["'](/ib?/[^"']+)["'][^>]{0,180}\balt=["']Cover image["']"#,meta)
        let cover = Flibusta.link(image,in:Flibusta.base)
        let year = first(#"издание\s+(\d{4})\s+г\."#,meta)
        let series = captures(#"<a href=["']/s/([1-9][0-9]{0,11})["']>([^\n]{1,350}?)</a>"#,meta).first
        let added = day(first(#"Добавлена:\s*(\d{2}\.\d{2}\.\d{4})"#,meta))
        let blurb = header.map { Flibusta.annotation(String(main[$0.upperBound...].prefix(16000))) } ?? ""
        let names = captures(#"<a href=["']/a/\d+["']>([^<]{1,180})</a>"#,meta,limit:4).map { Flibusta.annotation($0[0]) }
        let genre = Flibusta.annotation(first(#"<a href=["']/g/[a-z_0-9-]+["'][^>]{0,250}>([^<]{1,160})</a>"#,meta))
        return OPDSBook(id:item.id,title:item.title,author:names.isEmpty ? item.author : names.joined(separator:", "),
            genre:genre.isEmpty ? item.genre : genre,year:year.isEmpty ? item.year : year,language:item.language,
            blurb:blurb == "отсутствует" || blurb.isEmpty ? item.blurb : blurb,
            cover:cover ?? item.cover,links:links,series:series.map { Flibusta.annotation($0[1]) } ?? item.series,
            seriesURL:series.map { Flibusta.base.appendingPathComponent("s/"+$0[0]) } ?? item.seriesURL,
            addedDay:added ?? item.addedDay)
    }
}

extension CatalogDates {
    // The site wraps matching parts of words in <b> or <span>. Removing the
    // tags without adding spaces keeps words such as "<b>Дом</b>ик" intact.
    private static func searchLabel(_ raw:String) -> String {
        let stripped = raw.replacingOccurrences(of:#"(?i)</?(?:b|span|strong|em)\b[^>]{0,255}>"#,
                                               with:"",options:.regularExpression)
        return Flibusta.annotation(stripped)
    }

    static func webSearch(_ html:String, from url:URL) throws -> OPDSPage {
        guard Flibusta.trusted(url), url.path == "/booksearch",
              let params = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems,
              let term = params.first(where:{ $0.name == "ask" })?.value,
              let page = Int(params.first(where:{ $0.name == "page" })?.value ?? "0"),
              (0...100_000).contains(page) else { throw OPDSFailure.badFeed }
        let authors = params.contains { $0.name == "cha" && $0.value == "on" }
        let books = params.contains { $0.name == "chb" && $0.value == "on" }
        guard authors != books, let base = Flibusta.search(term,scope:authors ? .authors : .books)
        else { throw OPDSFailure.badFeed }

        // A sidebar contains unrelated books. Only trust the selected results
        // list, including on pages that also have a series or genre section.
        let end = html.range(of:#"(?i)\bid\s*=\s*['"]sidebar-right['"]"#,options:.regularExpression)?.lowerBound
        let main = String(html[..<(end ?? html.endIndex)])
        let title = authors ? "(?:писатели|авторы)" : "книги"
        let header = #"(?i)<h3\b[^>]{0,256}>\s*Найденные\s+"# + title + #"\b[^<]{0,160}</h3>\s*<ul\b[^>]{0,120}>"#
        guard let start = main.range(of:header,options:.regularExpression),
              let finish = main.range(of:"</ul>",options:.caseInsensitive,range:start.upperBound..<main.endIndex) else {
            if main.contains("/booksearch"),
               main.range(of:#"(?i)<p>\s*Ничего не найдено\b"#,options:.regularExpression) != nil { return OPDSPage() }
            throw OPDSFailure.badFeed
        }
        let list = String(main[start.upperBound..<finish.lowerBound])
        let links = #"<li\b[^>]{0,80}>\s*<a\s+href=["']/([ab])/([1-9][0-9]{0,11})["'][^>]{0,256}>([\s\S]{1,2048}?)</a>([\s\S]{0,8192}?)</li>"#
        var known = Set<String>()
        var result = OPDSPage()
        for row in captures(links,list,limit:100) {
            guard row[0] == (authors ? "a" : "b") else { continue }
            let name = searchLabel(row[2])
            guard !name.isEmpty, known.insert(row[1]).inserted else { continue }
            if authors {
                // Aliases point back to the primary author. Only the leading
                // link represents a search hit.
                let counts = captures(#"\(([0-9]{1,9}\s+(?:книг[аи]?|перевод(?:а|ов)?))\)"#,row[3],limit:2)
                result.authors.append(OPDSAuthor(id:row[1],name:String(name.prefix(240)),
                    count:counts.map { $0[0] }.joined(separator:" · ")))
            } else {
                let writers = captures(#"<a\s+href=["']/a/[1-9][0-9]{0,11}["'][^>]{0,256}>([\s\S]{1,1024}?)</a>"#,
                                       row[3],limit:8).map { searchLabel($0[0]) }.filter { !$0.isEmpty }
                result.books.append(OPDSBook(id:row[1],title:String(name.prefix(350)),
                    author:String(writers.joined(separator:", ").prefix(240)),genre:"",year:"",language:"",
                    blurb:"",cover:nil,links:[:],needsDetails:true))
            }
        }
        guard !known.isEmpty else { throw OPDSFailure.badFeed }
        // Recreate the next URL from the original query. Never follow a
        // third-party link or trust parameters from an HTML anchor.
        if page < 100_000, main.range(of:#"(?i)<li\b[^>]{0,160}\bclass=["']pager-next\b"#,options:.regularExpression) != nil {
            result.next = URL(string:base.absoluteString + "&page=\(page + 1)")
        }
        return result
    }
}

extension CatalogDates {
    // The site sometimes appends unrelated form fields to its pagination links.
    // Accept only the next page number and recreate the request from our own URL.
    private static func nextArrival(_ html:String, _ url:URL, genres:Bool) -> URL? {
        let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
        let value = query.first(where:{ $0.name == "page" })?.value ?? "0"
        guard let page = Int(value), (0..<10_000).contains(page),
              var parts = URLComponents(url:genres ? Flibusta.newGenres : Flibusta.newBooks,
                                        resolvingAgainstBaseURL:false) else { return nil }
        let next = String(page + 1)
        let pattern = #"<a\s+[^>]{0,250}href=["']/new\?page=([0-9]{1,5})(?=[&"'])"#
        guard captures(pattern,html,limit:32).contains(where:{ $0.first == next }) else { return nil }
        parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name:"page",value:next)]
        return parts.url
    }

    static func webList(_ html:String, from url:URL) throws -> OPDSPage {
        guard Flibusta.trusted(url), html.utf8.count <= 4_000_000,
              let heading = html.range(of:#"<h1\s+class=["']title["']>[^<]{1,400}</h1>"#,
                                       options:[.regularExpression,.caseInsensitive]) else { throw OPDSFailure.badFeed }
        let title = Flibusta.annotation(String(html[heading]))
        let news = url.path == Flibusta.newBooks.path
        let byAuthor = url.path.hasPrefix("/a/")
        guard !title.isEmpty, news || byAuthor || url.path.hasPrefix("/s/") else { throw OPDSFailure.badFeed }
        var result = OPDSPage()
        result.title = title
        var main = html[heading.upperBound...]
        if let stop = main.range(of:#"\bid=["']sidebar-right["']"#,options:.regularExpression) {
            main = main[..<stop.lowerBound]
        }
        var owner = byAuthor ? title : ""
        if news {
            // Same list, two views. The annotated view has 25 books and the
            // compact view groups the latest 50 additions by their genre links.
            let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            let genres = !query.contains(where:{ $0.name == "sa" })
            if let pager = main.range(of:#"class=["']item-list["']"#,options:.regularExpression) {
                result.next = nextArrival(String(main[pager.lowerBound...].prefix(16_384)),url,genres:genres)
                main = main[..<pager.lowerBound]
            }
            if genres {
                let tag = #"<a\s+href=["']/g/([0-9]{1,12})["']\s+class=["']genre["']([^>]{0,160})>([^<]{1,320})</a>"#
                var seen = Set<String>()
                for fields in captures(tag,String(main),limit:600) {
                    let code = first(#"\bname=["']([a-z0-9_-]{1,80})["']"#,fields[1])
                    let name = Flibusta.annotation(fields[2])
                    guard !name.isEmpty, seen.insert(fields[0]).inserted,
                          let link = Flibusta.link("/g/" + (code.isEmpty ? fields[0] : code),in:url) else { continue }
                    result.sections.append(OPDSSection(title:name,count:"",url:link))
                }
                guard !result.sections.isEmpty else { throw OPDSFailure.badFeed }
                return result
            }
        } else if byAuthor {
            // A biography above the list and the reviews below it can also
            // contain edition links. Only the book selection form is relevant.
            guard let form = main.range(of:#"<form\s+method=["']POST["']\s+action=["']/a/[0-9]+["']>"#,
                                        options:[.regularExpression,.caseInsensitive]),
                  let end = main[form.upperBound...].range(of:"</form>") else { throw OPDSFailure.badFeed }
            main = main[form.upperBound..<end.lowerBound]
        } else {
            let credits = first(#"<b>Авторы:</b>\s*</td>\s*<td>([\s\S]{1,1500}?)</td>"#,String(main.prefix(8000)))
            owner = String(Flibusta.annotation(credits).prefix(240))
            if let form = main.range(of:"</form>") { main = main[form.upperBound...] }
        }
        try readDirectRows(String(main), from:url, owner:owner, into:&result)
        guard !result.books.isEmpty else { throw OPDSFailure.badFeed }
        return result
    }

    private static func readDirectRows(_ html:String, from url:URL, owner:String, into result:inout OPDSPage) throws {
        let row = #"<h4>\s*(\d{2}\.\d{2}\.\d{4})\s*</h4>|<p\s+class=["']genre["']>([\s\S]{1,2000}?)</p>|<a\s+href=["']/b/([1-9][0-9]{0,11})["']>([^<]{1,900})</a>"#
        let pattern = try NSRegularExpression(pattern:row,options:.caseInsensitive)
        let text = html as NSString
        var marks = [NSTextCheckingResult]()
        pattern.enumerateMatches(in:html,range:NSRange(location:0,length:text.length)) { match,_,stop in
            if let match { marks.append(match) }
            if marks.count >= 12_000 { stop.pointee = true }
        }
        guard marks.count < 12_000 else { throw OPDSFailure.tooLarge }
        var known = Set<String>()
        var date:String?, genre = ""
        for (index,mark) in marks.enumerated() {
            if index % 32 == 0 { try Task.checkCancellation() }
            if mark.range(at:1).location != NSNotFound {
                date = day(text.substring(with:mark.range(at:1)))
                genre = ""
                continue
            }
            if mark.range(at:2).location != NSNotFound {
                genre = String(Flibusta.annotation(text.substring(with:mark.range(at:2))).prefix(160))
                continue
            }
            let id = text.substring(with:mark.range(at:3))
            guard !known.contains(id) else { continue }
            let start = NSMaxRange(mark.range)
            let end = index+1 < marks.count ? marks[index+1].range.location : text.length
            let tail = text.substring(with:NSRange(location:start,length:min(10_000,end-start)))
            let cut = tail.range(of:#"<(?:br\b|/div\b|p\b|img\b)"#,options:.regularExpression)
            let line = String(tail[..<(cut?.lowerBound ?? tail.endIndex)])
            let size = line.range(of:#"<span\s+style=["']?size["']?>"#,options:.regularExpression)
            let links = formats(line,id:id)
            let title = String(Flibusta.annotation(text.substring(with:mark.range(at:4))).prefix(350))
            guard !title.isEmpty, size != nil || !links.isEmpty else { continue }
            // Translator credits precede the size. Author links follow it.
            let names = captures(#"<a href=["']/a/[0-9]+["']>([^<]{1,200})</a>"#,
                                 String(line[(size?.upperBound ?? line.startIndex)...]),limit:4)
                .map { Flibusta.annotation($0[0]) }.joined(separator:", ")
            var blurb = ""
            if let cut, tail[cut.lowerBound...].hasPrefix("<p>") {
                let summary = tail[cut.lowerBound...]
                let stop = summary.range(of:"</div>")?.lowerBound ?? summary.endIndex
                blurb = Flibusta.annotation(String(summary[..<stop]))
            }
            let series = captures(#"<a href=["']/s/([0-9]{1,12})["']>(.{1,450}?)</a>"#,line).first
            let seriesName = series.map { Flibusta.annotation($0[1]) } ?? (url.path.hasPrefix("/s/") ? result.title : "")
            let seriesLink = series.flatMap { Flibusta.link("/s/"+$0[0],in:url) }
            result.books.append(OPDSBook(id:id,title:title,author:names.isEmpty ? owner : names,
                genre:genre,year:"",language:"",blurb:blurb,cover:nil,links:links,series:seriesName,
                seriesURL:seriesLink,addedDay:date,needsDetails:true))
            known.insert(id)
        }
    }
}
