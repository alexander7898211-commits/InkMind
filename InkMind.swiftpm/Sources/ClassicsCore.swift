import Foundation
import CryptoKit

// Source prefixes are part of saved libraries. Keep the original GitHub IDs intact.
enum CatalogOrigin: String, CaseIterable {
    case github = "GitHub", flibusta = "Флибуста"

    var prefix: String { self == .github ? "victorvwier/russian_literature/" : "flibusta:" }

    init?(sourceID: String?) {
        guard let sourceID, let match = Self.allCases.first(where:{ sourceID.hasPrefix($0.prefix) }) else { return nil }
        self = match
    }
}

struct Classic: Identifiable, Codable, Hashable {
    let id: Int
    let path, title, author, genre: String
    let words, bytes: Int
    let digest: String
    var sourceID: String { CatalogOrigin.github.prefix + String(id) }

    func minutes(_ pace: Int) -> Int {
        let wpm = max(1, pace)
        return max(1, (words + wpm - 1) / wpm)
    }

    func duration(_ pace: Int) -> String {
        let m = minutes(pace)
        if m < 60 { return "\(m) мин" }
        return m % 60 == 0 ? "\(m / 60) ч" : "\(m / 60) ч \(m % 60) мин"
    }

    func checkedText(_ data: Data) throws -> String {
        guard data.count == bytes, SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined() == digest,
              let text = String(data:data,encoding:.utf8), !text.isEmpty else { throw CatalogError.corrupt }
        return text
    }

    func makeEPUB(_ text: String, cover: Data?, folder: URL) throws -> URL {
        var blocks = [ReflowBlock]()
        let heading = try NSRegularExpression(pattern:
            #"^(?:глава|часть|том|книга|действие|явление)\s+(?:[IVXLCDM]+|\d+|первая|вторая|третья|четвертая|четвёртая|пятая|шестая|седьмая|восьмая|девятая|десятая|первый|второй|третий|четвёртый|четвертый|первое|второе|третье)[.:]?(?:\s+.{1,55})?$|^(?:пролог|эпилог|предисловие)$"#,
            options:.caseInsensitive)
        text.enumerateLines { row, stop in
            if Task.isCancelled { stop = true; return }
            let line = row.trimmingCharacters(in:.whitespaces)
            guard !line.isEmpty else { return }
            let section = line.utf8.count <= 200 &&
                heading.firstMatch(in:line,range:NSRange(location:0,length:line.utf16.count)) != nil
            blocks.append(ReflowBlock(plain:line, markup:PaperFlow.xml(line), level:section ? 1 : 0))
        }
        try Task.checkCancellation()
        return try EPubWriter.write(blocks,title:title,author:author,center:true,folder:folder,
                                    cover:cover,genre:genre)
    }
}

enum CatalogError: LocalizedError {
    case unavailable, corrupt, response
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Не удалось открыть указатель книг."
        case .corrupt: return "Текст не совпал с оригиналом. Загрузите книгу ещё раз."
        case .response: return "GitHub не отдал файл книги. Попробуйте позже."
        }
    }
}

enum ClassicLength: String, CaseIterable {
    case all = "Любое время", short = "До 15 мин", evening = "От 15 мин до часа",
         long = "От 1 до 5 часов", epic = "Больше 5 часов"
    func includes(_ minutes: Int) -> Bool {
        switch self {
        case .all: return true
        case .short: return minutes <= 15
        case .evening: return (16...60).contains(minutes)
        case .long: return (61...300).contains(minutes)
        case .epic: return minutes > 300
        }
    }
}

enum ClassicOrder: String, CaseIterable {
    case picks = "Выбор редакции", short = "Сначала короткие", long = "Сначала длинные",
         author = "По автору", title = "По названию"
}

struct ClassicIndex {
    struct Manifest: Decodable {
        let revision: String
        let items: [Classic]
    }
    static let source = URL(string:"https://github.com/victorvwier/russian_literature")!
    static let selection = [1845,69,436,29,1494,107,1099,12,976,480,1199,1010,94,5,96,472,980,11,78,
                            1022,991,475,7,1250,1544,1335,440,17,1146,1232,1016,1180,455,473,987,4302]
    let revision: String
    let items: [Classic]
    let genres: [String]
    private let keys: [Int:String]
    private let ranking: [Int:Int]

    static func normalize(_ input: String) -> String {
        input.lowercased().replacingOccurrences(of:"ё",with:"е")
            .split(whereSeparator:{ !$0.isLetter && !$0.isNumber }).joined(separator:" ")
    }

    init(data: Data) throws {
        let index = try JSONDecoder().decode(Manifest.self,from:data)
        guard index.revision.count == 40, index.revision.allSatisfy(\.isHexDigit), !index.items.isEmpty,
              Set(index.items.map(\.id)).count == index.items.count else { throw CatalogError.unavailable }
        revision = index.revision
        items = index.items
        genres = Set(index.items.map(\.genre)).sorted()
        keys = Dictionary(uniqueKeysWithValues:index.items.map {
            ($0.id, Self.normalize([$0.title,$0.author,$0.genre].joined(separator:" ")))
        })
        ranking = Dictionary(uniqueKeysWithValues: Self.selection.enumerated().map {($0.element,$0.offset)})
    }

    func search(_ query: String, genre: String = "", length: ClassicLength = .all,
                pace: Int = 200, order: ClassicOrder = .picks, saved: Set<Int>? = nil,
                author: String? = nil) -> [Classic] {
        let tokens = Self.normalize(query).split(separator:" ").map(String.init)
        var found = items.filter { item in
            guard (genre.isEmpty || genre == item.genre), author == nil || item.author == author,
                  saved?.contains(item.id) ?? true, length.includes(item.minutes(pace)) else { return false }
            let key = keys[item.id] ?? ""
            return tokens.allSatisfy { key.contains($0) }
        }
        found.sort { a,b in
            switch order {
            case .short: return a.words < b.words
            case .long: return a.words > b.words
            case .title: return a.title < b.title
            case .author:
                let lhs = a.author.split(separator:" ").last ?? ""
                let rhs = b.author.split(separator:" ").last ?? ""
                return lhs == rhs ? a.title < b.title : lhs < rhs
            case .picks:
                // Alternate authors and forms behind the hand-picked first shelf.
                let lhs = ranking[a.id] ?? (100 + (a.id * 7919) % 10007)
                let rhs = ranking[b.id] ?? (100 + (b.id * 7919) % 10007)
                return lhs < rhs
            }
        }
        return found
    }

    func url(for item: Classic) throws -> URL {
        let components = item.path.components(separatedBy:"/")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn:"-._~/")
        guard components.count == 3, components[0] == "books",
              components.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }),
              let path = item.path.addingPercentEncoding(withAllowedCharacters:allowed),
              let url = URL(string:"https://raw.githubusercontent.com/victorvwier/russian_literature/\(revision)/\(path)") else {
            throw CatalogError.unavailable
        }
        return url
    }

    func download(_ item: Classic) async throws -> String {
        let request = URLRequest(url:try url(for:item),cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:40)
        let (file,response) = try await URLSession.shared.download(for:request)
        defer { try? FileManager.default.removeItem(at:file) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == "raw.githubusercontent.com" else { throw CatalogError.response }
        guard try file.resourceValues(forKeys:[.fileSizeKey]).fileSize == item.bytes,
              (1...8_388_608).contains(item.bytes) else { throw CatalogError.corrupt }
        return try item.checkedText(Data(contentsOf:file,options:.mappedIfSafe))
    }
}
