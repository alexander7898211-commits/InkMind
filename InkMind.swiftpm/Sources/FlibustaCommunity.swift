import Foundation

// Public web pages supply the discussion fields omitted from the OPDS feeds.
// Use only the requested edition and the main forum tables. Sidebars list unrelated books.
struct FlibustaCommunity {
    enum Target: Hashable {
        case reviews(String), forum, section(String), topic(String)

        private var path: String? {
            switch self {
            case .reviews(let id): return Self.valid(id) ? "/b/" + id : nil
            case .forum: return "/forum"
            case .section(let id): return Self.valid(id) ? "/forum/" + id : nil
            case .topic(let id): return Self.valid(id) ? "/node/" + id : nil
            }
        }

        private static func valid(_ value: String) -> Bool {
            (1...12).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) }
        }

        func url(page: Int = 0) -> URL? {
            guard let path, (0...100_000).contains(page) else { return nil }
            return URL(string:"https://flibusta.is" + path + (page > 0 ? "?page=\(page)" : ""))
        }
    }

    struct Link: Identifiable, Hashable {
        let target: Target
        let title: String
        let detail: String
        var id: Target { target }
    }

    struct Post {
        let author: String
        let details: String
        let text: String
    }

    struct Rating {
        let average: Double
        let count: Int
    }

    static let maxBytes = 2_000_000
    var links = [Link]()
    var posts = [Post]()
    var rating: Rating?
    var next: Int?
    var last: Int?

    static func parse(_ data: Data, target: Target, page: Int = 0) -> Self? {
        guard target.url(page:page) != nil, data.count <= maxBytes,
              let html = String(data:data,encoding:.utf8) else { return nil }
        var result = Self()
        let main = html.components(separatedBy:"id=\"sidebar-right\"").first ?? ""
        switch target {
        case .reviews(let id):
            // Empty newann is the normal book page with no ratings.
            guard let mark = main.range(of:#"id=['"]newann['"]"#,options:.regularExpression) else { return nil }
            let stats = String(main[mark.upperBound...].prefix(512))
            let line = between(stats,"<p>","</p>")
            let values = groups(#"Оценки:\s*([0-9]{1,9})\s*(?::|[^<]{0,80}?среднее)\s*([0-9](?:[.,][0-9]{1,3})?)\s*$"#,in:line)
            if values.count == 2, let count = Int(values[0]), count > 0,
               let average = Double(values[1].replacingOccurrences(of:",",with:".")),
               (0...5).contains(average) {
                result.rating = Rating(average:average,count:count)
            }
            let reviews = String(main[..<mark.lowerBound]).components(separatedBy:"<span class=\"container_\(id)\"")
            for part in reviews.dropFirst().prefix(300) {
                guard let end = part.range(of:"</span>"), let br = part.range(of:#"<br\s*/?>"#,options:.regularExpression),
                      br.upperBound <= end.lowerBound else { continue }
                let header = String(part[..<br.lowerBound])
                let writer = plain(between(header,"<b>","</b>"))
                guard !writer.isEmpty, let nameEnd = header.range(of:"</b>") else { continue }
                let detail = plain(String(header[nameEnd.upperBound...]))
                let body = plain(String(part[br.upperBound..<end.lowerBound]))
                result.posts.append(Post(author:writer,details:detail,text:body))
            }
            return result
        case .forum, .section:
            let root = target == .forum
            let table = between(main,root ? "<table id=\"forum-0\"" : "<table id=\"forum-topic-","</table>")
            var seen = Set<Target>()
            for row in table.components(separatedBy:"<tr ").dropFirst().prefix(120) {
                let pattern = root
                    ? #"<div class="name">\s*<a href="/forum/([0-9]{1,12})">([^<]+)</a>"#
                    : #"<td class="title">\s*(?:Sticky:\s*)?<a href="/node/([0-9]{1,12})">([^<]+)</a>"#
                let match = groups(pattern,in:row)
                guard match.count == 2 else { continue }
                let target: Target = root ? .section(match[0]) : .topic(match[0])
                guard seen.insert(target).inserted else { continue }
                let count = plain(between(row,root ? "class=\"num num-topics\">" : "class=\"num num-replies\">","</div>"))
                let detail = Int(count) == nil ? "" : (root ? "Тем · " : "Ответов · ") + count
                result.links.append(Link(target:target,title:plain(match[1]),detail:detail))
            }
            guard !result.links.isEmpty else { return nil }
        case .topic:
            for part in main.components(separatedBy:"<div class=\"post-info clear-block\">").dropFirst().prefix(120) {
                let name = plain(between(part,"class=\"author-pane-line author-name\">","</div>"))
                let time = plain(between(part,"class=\"posted-on\">","</div>"))
                let panel = between(part,"class=\"forum-post-panel-main clear-block\">","<div class=\"forum-post-footer")
                guard let opening = panel.range(of:"<div class=\"content\">") else { continue }
                let content = plain(String(panel[opening.upperBound...]))
                guard !content.isEmpty || !name.isEmpty else { continue }
                result.posts.append(Post(author:name,details:time,text:content))
            }
            guard !result.posts.isEmpty else { return nil }
        }
        // Never follow arbitrary anchors. Reconstruct page links for this exact route.
        func pageNumber(_ marker: String) -> Int? {
            let item = between(main,"class=\"pager-" + marker,"</li>")
            let path = between(item,"href=\"","\"")
            let raw = path.components(separatedBy:"?page=")
            guard raw.count == 2, let n = Int(raw[1]), n > page, let url = target.url(page:n),
                  path == url.path + "?page=\(n)" else { return nil }
            return n
        }
        result.next = pageNumber("next")
        result.last = pageNumber("last")
        return result
    }

    private static func between(_ string: String, _ left: String, _ right: String) -> String {
        guard let start = string.range(of:left),
              let end = string.range(of:right,range:start.upperBound..<string.endIndex) else { return "" }
        return String(string[start.upperBound..<end.lowerBound])
    }

    private static func groups(_ pattern: String, in string: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern:pattern,options:.caseInsensitive),
              let match = regex.firstMatch(in:string,range:NSRange(location:0,length:string.utf16.count)) else { return [] }
        return (1..<match.numberOfRanges).compactMap { i in
            Range(match.range(at:i),in:string).map { String(string[$0]) }
        }
    }

    // Render plain text only. No WebKit, remote images, author-supplied links or HTML execution.
    private static func plain(_ fragment: String) -> String {
        var value = String(fragment.prefix(24_000))
        value = value.replacingOccurrences(of:#"(?is)<(script|style)\b[^>]*>.*?</\1\s*>"#,with:"",options:.regularExpression)
        value = value.replacingOccurrences(of:#"(?i)<(?:br\s*/?|/p|/blockquote|/li|/div)>"#,with:"\n",options:.regularExpression)
        value = value.replacingOccurrences(of:#"<[^<>]{1,2048}>"#,with:"",options:.regularExpression)
        for (escaped,plain) in [("&nbsp;"," "),("&#160;"," "),("&laquo;","«"),("&raquo;","»"),
                                ("&quot;","\""),("&apos;","'"),("&#039;","'"),("&#39;","'"),
                                ("&mdash;","—"),("&ndash;","–"),("&hellip;","…"),("&lt;","<"),("&gt;",">"),("&amp;","&")] {
            value = value.replacingOccurrences(of:escaped,with:plain)
        }
        return value.split(whereSeparator:\.isNewline).map {
            $0.split(whereSeparator:\.isWhitespace).joined(separator:" ")
        }.filter { !$0.isEmpty }.joined(separator:"\n")
    }
}
