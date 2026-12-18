import Foundation

extension CoreTests {
    static func testPictureLines() throws {
        let data = try Data(contentsOf:URL(fileURLWithPath:"build/fixtures/Illustrated.epub"))
        let book = try BookText.decode(data,type:"epub")
        precondition(book.media.pictures == [1] && book.images[1]?.first == 137)
        let chapter = book.sections[0]
        let places = PictureLine.find(in:chapter,available:Set(book.media.pictures))
        precondition(places.count == 1 && places[0].number == 1)
        let text = chapter as NSString
        precondition(text.substring(to:places[0].range.location).contains("астролябия"))
        precondition(text.substring(from:NSMaxRange(places[0].range)).contains("Следующий абзац"))
        let sample = "Книга 🕯\n⟦Иллюстрация 1⟧\n⟦Иллюстрация 2⟧\nВ тексте ⟦Иллюстрация 1⟧\n⟦Таблица 1⟧"
        let lines = PictureLine.find(in:sample,available:[1])
        precondition(lines.count == 1 && (sample as NSString).substring(with:lines[0].range) == "⟦Иллюстрация 1⟧")
        precondition(PictureLine.find(in:sample,available:[]).isEmpty)
        let landscape = CGSize(width:400,height:250)
        let portrait = CGSize(width:410,height:690)
        precondition(PictureLine.fit(.zero,page:portrait) == nil)
        for size in [landscape,portrait] {
            for image in [CGSize(width:50,height:25),CGSize(width:1000,height:500),CGSize(width:300,height:2100)] {
                guard let frame = PictureLine.fit(image,page:size) else { preconditionFailure() }
                precondition(frame.width < size.width && frame.height < size.height)
                precondition(frame.width <= image.width && frame.height <= image.height)
            }
        }
        print("Inline picture ranges, embedded EPUB image and page fitting passed")
    }
}
