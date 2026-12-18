import Foundation

// The OPDS <updated> field repeats the feed generation time. The public lists
// supply actual calendar headings. Join by edition ID only, never by position.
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

    static func series(in raw:String) -> String {
        let value = first(#"(?:^|<br\s*/?>|\n)\s*Серия:\s*([^<\n]{1,250})"#,String(raw.suffix(3000)))
        return Flibusta.annotation(value)
    }

    static func day(_ value:String) -> String? {
        let parts = value.split(separator:".").compactMap { Int($0) }
        guard parts.count == 3, (1900...2200).contains(parts[2]), (1...12).contains(parts[1]) else { return nil }
        let leap = parts[2] % 4 == 0 && (parts[2] % 100 != 0 || parts[2] % 400 == 0)
        let days = [31,leap ? 29 : 28,31,30,31,30,31,31,30,31,30,31]
        guard (1...days[parts[1]-1]).contains(parts[0]) else { return nil }
        return String(format:"%04d-%02d-%02d",parts[2],parts[1],parts[0])
    }

    static func additions(_ html:String) -> [String:String] {
        let tokens = captures(#"<h4>\s*(\d{2}\.\d{2}\.\d{4})\s*</h4>|name=["']bchk(\d{1,12})["']"#,html,limit:160)
        var date:String?
        var index = [String:String]()
        for token in tokens {
            if !token[0].isEmpty { date = day(token[0]) }
            else if let date { index[token[1]] = date }
        }
        return index
    }

    // Some /opds/genres/<group> responses contain just an XML declaration.
    // The public /g index provides the same groups and permanent genre codes.
    static func genres(_ html:String, group:String? = nil) throws -> OPDSPage {
        var result = OPDSPage()
        let tokens = captures(#"<h3>\s*([^<]{1,180})</h3>|<a href=["']/g/([a-z0-9_-]{1,80})["']>([^<]{1,280})</a>\s*\([^)]{1,100}\)\s*-\s*(\d+)"#,html,limit:800)
        var selected = false
        var known = Set<String>()
        for token in tokens {
            if !token[0].isEmpty {
                let name = Flibusta.annotation(token[0])
                guard let group else {
                    if !name.isEmpty, !name.contains("/"), known.insert(name).inserted {
                        result.sections.append(OPDSSection(title:name,count:"",url:Flibusta.genres.appendingPathComponent(name)))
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
        let next = min(Int(current ?? "") ?? 0,1_000_000) + 1
        let link = first("<a [^>]{0,300}href=[\"'](/g/[a-z0-9_-]+\\?page=\(next))[\"']",html)
        if !link.isEmpty { result.next = Flibusta.link(link,in:url) }
        guard !result.books.isEmpty else { throw OPDSFailure.badFeed }
        return result
    }

    static func details(_ html:String, for item:OPDSBook) throws -> OPDSBook {
        guard let numeric = Int(item.id), String(numeric) == item.id, numeric > 0 else { throw OPDSFailure.badFeed }
        let main = String(html.components(separatedBy:"<hr").first ?? html)
        guard first(#"var\s+bookId\s*=\s*(\d+)"#,main) == item.id else { throw OPDSFailure.badFeed }
        var links = [OPDSFormat:URL]()
        let linkPattern = "<a href=[\"']/b/\(item.id)/(download|fb2|epub|mobi|txt|rtf|pdf|djvu|docx)[\"']>([^<]{1,70})</a>"
        for fields in captures(linkPattern,main,limit:15) {
            let code = fields[0] == "download" ? first(#"\b(epub|fb2|pdf|rtf|txt|djvu|mobi|docx)\b"#,fields[1]) : fields[0]
            guard let format = OPDSFormat(rawValue:code.lowercased()) else { continue }
            let suffix = fields[0] == "download" ? "download" : fields[0] + "/opds"
            links[format] = Flibusta.base.appendingPathComponent("b/\(item.id)/"+suffix)
        }
        let cover = Flibusta.link(first(#"<img src=["'](/ib?/[^"']+)["']\s+alt=["']Cover image["']"#,main),in:Flibusta.base)
        let year = first(#"издание\s+(\d{4})\s+г\."#,main)
        let series = captures(#"<a href=["']/s/(\d+)["']>([^\n]{1,350}?)</a>"#,main).first
        let added = day(first(#"Добавлена:\s*(\d{2}\.\d{2}\.\d{4})"#,main))
        let summary = main.components(separatedBy:"<h2>Аннотация</h2>")
        let blurb = summary.count == 2 ? Flibusta.annotation(summary[1]) : ""
        let names = captures(#"<a href=["']/a/\d+["']>([^<]{1,180})</a>"#,main,limit:4).map { Flibusta.annotation($0[0]) }
        return OPDSBook(id:item.id,title:item.title,author:names.isEmpty ? item.author : names.joined(separator:", "),
            genre:item.genre,year:year,language:item.language,blurb:blurb == "отсутствует" ? "" : blurb,
            cover:cover,links:links,series:series.map { Flibusta.annotation($0[1]) } ?? "",
            seriesURL:series.map { Flibusta.base.appendingPathComponent("opds/sequencebooks/"+$0[0]) },
            addedDay:added ?? item.addedDay)
    }
}
