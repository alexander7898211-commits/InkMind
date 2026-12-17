import Foundation
import CryptoKit

extension CoreTests {
    static func testClassics() throws {
        let path = "InkMind.swiftpm/Sources/Resources/Classics.json"
        let index = try ClassicIndex(data:Data(contentsOf:URL(fileURLWithPath:path)))
        precondition(index.items.count == 3752 && index.genres.count >= 8)
        let short = index.search("достоевск   Белые",length:.all)
        precondition(short.contains(where:{$0.id == 29}))
        let result = index.search("наказание Федор",genre:"Роман")
        precondition(result.first?.id == 69 && result[0].author.contains("ё"))
        precondition(index.search("Чехов",saved:[464,5]).map(\.id) == [464])
        precondition(index.search("фывапролдж").isEmpty)
        let selected = index.search("",length:.short,order:.short)
        precondition(!selected.isEmpty && selected.allSatisfy{$0.minutes(200) <= 15})
        precondition(selected[0].words <= selected.last!.words)
        precondition(index.search("",order:.long).first?.id == 11)
        for item in index.items {
            let url = try index.url(for:item)
            precondition(url.host == "raw.githubusercontent.com" && url.fragment == nil && url.query == nil)
            precondition(url.absoluteString.removingPercentEncoding!.hasSuffix("/" + item.path))
            precondition(!item.title.isEmpty && item.words > 0 && item.bytes > 0 && item.digest.count == 64)
        }
        let text = "Глава 1\nСтрока & <пример>.\nВторая строка\nГлава 2\nКонец."
        let payload = Data(text.utf8)
        let book = Classic(id:1,path:"books/Автор/Книга_1",title:"История & рассказ",author:"Автор",
                           genre:"Повесть",words:300,bytes:payload.count,
                           digest:SHA256.hash(data:payload).map{String(format:"%02x",$0)}.joined())
        let checked = try book.checkedText(payload)
        precondition(checked == text && book.minutes(200) == 2 && book.minutes(300) == 1)
        var wrong = payload
        wrong[0] ^= 1
        do { _ = try book.checkedText(wrong); preconditionFailure("Accepted corrupt book") }
        catch CatalogError.corrupt {}
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let epub = try book.makeEPUB(checked,cover:nil,folder:folder)
        let parsed = try BookText.decode(Data(contentsOf:epub),type:"epub")
        precondition(parsed.title == book.title && parsed.author == book.author && parsed.genre == book.genre)
        precondition(parsed.sections.joined(separator:"\n") == text && parsed.media.headings.count == 2)
        print("Verified 3752 catalog entries, search, integrity, genre, duration and EPUB round-trip")
    }
}
