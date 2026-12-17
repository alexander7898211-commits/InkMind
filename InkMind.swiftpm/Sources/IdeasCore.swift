import Foundation

struct ReadingMaterial: Identifiable {
    var id = UUID()
    let title: String
    let text: String
    var quotes = ""
    var comparison = false
    var excerpt = false

    static func chapter(_ first: Chapter, next: Chapter?, sections: [String]) -> (String,Bool) {
        let end = next?.index ?? sections.count
        var fragments = [String]()
        var budget = 48000
        guard sections.indices.contains(first.index) else { return ("",false) }
        for i in first.index...min(end,sections.count - 1) {
            let ns = sections[i] as NSString
            let a = i == first.index ? min(first.offset,ns.length) : 0
            let b = i == end ? min(next?.offset ?? ns.length,ns.length) : ns.length
            if a >= b { continue }
            let piece = ns.substring(with:NSRange(location:a,length:b-a))
            if piece.utf16.count > budget {
                let tail = String(decoding:piece.utf16.prefix(max(0,budget)),as:UTF16.self)
                fragments.append(tail)
                return (fragments.joined(separator:"\n"),true)
            }
            fragments.append(piece)
            budget -= piece.utf16.count + 1
        }
        return (fragments.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines),false)
    }

    /// Keep a modest per-request budget and split on spaces when possible.
    static func chunks(_ text: String, limit: Int = 6000) -> [String] {
        let source = text as NSString
        var result = [String]()
        var start = 0
        while start < source.length {
            var end = min(start + limit,source.length)
            if end < source.length {
                let last = source.rangeOfCharacter(from:.whitespacesAndNewlines,options:.backwards,
                    range:NSRange(location:start + limit * 3 / 4,length:limit - limit * 3 / 4))
                if last.location != NSNotFound { end = NSMaxRange(last) }
                else { end = NSMaxRange(source.rangeOfComposedCharacterSequence(at:end-1)) }
            }
            result.append(source.substring(with:NSRange(location:start,length:end-start)))
            start = end
        }
        return result
    }
}

enum TopicMatch {
    private static let common: Set<String> = ["этот","этого","такой","такая","один","после","когда","чтобы","который","себя","если",
        "было","была","были","быть","только","есть","очень","уже","сказал","сказала","сейчас","перед","потом","даже","здесь",
        "тогда","может","своей","которой","того","меня","него","снова","через","ничего","всего","какой","больше","таким",
        "что","своих","почти","человек","that","have","when","this","with","from","were","about","they","their","there"]
    private static let themes: [(String,[String])] = [
        ("Свобода",["свобод","невол","независим","рабств","освобожд","воля","волю","вольн","freedom","liberty"]),
        ("Память",["памят","вспом","забы","забвен","воспомин","прошло","прошлы","прошле","memory","memori","remember"]),
        ("Время",["врем","мгновен","вечност","вечнос","старени","time","eternity"]),
        ("Выбор",["выбор","решени","судьб","предопредел","выбир","ответствен","choice","fate"]),
        ("Власть",["власт","правител","государств","повелев","подчин","тиран","power"]),
        ("Любовь",["любов","любил","любит","люблю","влюб","нежност","привязанн","love"]),
        ("Одиночество",["одинок","одиноч","уедин","изгнан","отчужд","lonel","solitude"]),
        ("Страх и смелость",["страх","боят","боял","отваг","смел","трус","храбр","fear","courage"]),
        ("Знание",["истин","познан","сомнен","мудрос","знани","обучен","правд","truth","knowledge"]),
        ("Совесть",["совест","стыд","винов","вина","раскаян","прощен","долг","guilt","shame"]),
        ("Надежда",["надежд","надея","отчаян","надею","hope","despair"]),
        ("Путь",["дорог","странств","путешест","тропин","приключ","journey","road"])
    ]
    static func keys(_ quote: String) -> Set<String> {
        let words = quote.lowercased().replacingOccurrences(of:"ё",with:"е")
            .split(whereSeparator:{ !$0.isLetter }).map(String.init)
            .filter { $0.count >= 4 && !common.contains($0) }
        var keys = Set(words.filter { $0.count >= 5 }.map { String($0.prefix(6)) })
        for (name,roots) in themes where words.contains(where:{ word in roots.contains { word.hasPrefix($0) } }) {
            keys.insert("• " + name)
        }
        return keys
    }
    static func shared(_ a: Set<String>, _ b: Set<String>) -> [String] {
        a.intersection(b).sorted { x,y in
            if x.hasPrefix("• ") != y.hasPrefix("• ") { return x.hasPrefix("• ") }
            return x < y
        }
    }
}

/// A label is used only if explicitly present or supplied by the reader.
struct DefinitionText {
    static let parts = [("сущ.","существительное"),("прил.","прилагательное"),("гл.","глагол"),
                        ("нареч.","наречие"),("мест.","местоимение"),("числ.","числительное"),
                        ("прич.","причастие"),("деепр.","деепричастие"),("предл.","предлог"),
                        ("союз","союз"),("част.","частица"),("межд.","междометие")]
    let label: String
    let body: String
    init(word: String, meaning: String, custom: String? = nil) {
        let trim = CharacterSet.whitespacesAndNewlines
        var value = meaning.trimmingCharacters(in: trim)
        let escaped = NSRegularExpression.escapedPattern(for: word)
        let prefix = #"(?i)^(?:\*{1,2})?[«“"]?"# + escaped + #"[»”"]?(?:\*{1,2})?\s*(?:[-–—:]\s*|(?=\())"#
        if !escaped.isEmpty, let head = value.range(of:prefix,options:.regularExpression), head.upperBound < value.endIndex {
            value.removeSubrange(head)
        }
        var inferred = ""
        for (short, full) in Self.parts {
            let code = NSRegularExpression.escapedPattern(for:short)
            let rule = #"(?i)^\s*[*_]{0,2}(?:\((?:"# + code + "|" + full + #")\)|"# + code + #"(?=\s)|"# + full + #"(?=\s*[,.:—–-]))[*_]{0,2}\s*[,.:—–-]?\s*"#
            if let range=value.range(of:rule,options:.regularExpression),range.upperBound < value.endIndex {
                inferred=short
                value.removeSubrange(range)
                break
            }
        }
        label = custom ?? inferred
        body = value
    }
}

enum IdeaKind: String, CaseIterable {
    case excerpt = "Выделения и избранное", note = "Заметки", bookmark = "Закладки"
    case page = "Записи на вставных листах", reply = "Сохранённые ответы ИИ"
}

struct IdeaScope: Equatable {
    var books = Set<UUID>() // Empty only for the initial whole library.
    var kinds: Set<IdeaKind> = [.excerpt, .note, .bookmark, .page]
    var crossOnly = true

    func includes(_ book: UUID, _ kind: IdeaKind) -> Bool {
        (books.isEmpty || books.contains(book)) && kinds.contains(kind)
    }
    func canPair(_ a: UUID, _ b: UUID) -> Bool {
        !crossOnly || books.count == 1 || a != b
    }
}

struct IdeaPair: Identifiable {
    let a: Int, b: Int
    let shared: [String]
    var id: String { "\(a)-\(b)" }
    var score: Int { shared.reduce(0){ $0 + ($1.hasPrefix("• ") ? 5 : 1) } }
    static func label(_ name: String) -> String {
        if name.hasPrefix("• ") { return String(name.dropFirst(2)) }
        return name + (name.count == 6 ? "…" : "")
    }
    var caption: String {
        shared.isEmpty ? "Своё сопоставление" : shared.prefix(4).map(Self.label).joined(separator:" · ")
    }

    // Keep an inverted index of recent examples for each theme. Bound the work
    // for words repeated throughout a book. Manual choice always uses all rows.
    static func suggestions(_ rows: [(UUID,Set<String>)], scope: IdeaScope) -> [IdeaPair] {
        var index = [String:[Int]](), best = [IdeaPair]()
        for (i,current) in rows.enumerated() {
            if Task.isCancelled {return []}
            var scores = [Int:Int]()
            for key in current.1 {
                var old=index[key] ?? []
                for j in old where scope.canPair(rows[j].0,current.0) {
                    scores[j,default:0] += key.hasPrefix("• ") ? 5:1
                }
                if let first=old.firstIndex(where:{rows[$0].0 == current.0}),
                   old.lazy.filter({rows[$0].0 == current.0}).prefix(3).count == 3 { old.remove(at:first) }
                if old.count >= 24 { old.removeFirst() }
                old.append(i)
                index[key]=old
            }
            guard let j=scores.keys.max(by:{ l,r in
                let a=scores[l] ?? 0,b=scores[r] ?? 0
                return a == b ? l>r : a<b
            }) else {continue}
            best.append(IdeaPair(a:j,b:i,shared:TopicMatch.shared(current.1, rows[j].1)))
        }
        let sorted=best.sorted { a,b in
            a.score == b.score ? a.b<b.b : a.score>b.score
        }
        return Array(sorted.prefix(40))
    }
}
