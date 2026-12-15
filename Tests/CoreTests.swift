import Foundation
import CoreGraphics

@main
struct CoreTests {
    static func testInk() {
        let width = 72, height = 50
        var coverage = [UInt8](repeating: 0, count: width * height)
        // Two separate lines with strokes of varying weights and antialiased edges.
        for top in [2, 27] {
            for y in top..<(top + 18) {
                for x in [9, 23, 37, 51] {
                    for dx in -3...3 {
                        coverage[y * width + x + dx] = abs(dx) == 3 ? 100 : 255
                    }
                }
            }
        }
        let mask = InkMask(coverage: coverage, width: width, height: height)
        var previous = mask.stencil(at: 0)
        precondition(previous.allSatisfy { $0 == 255 })
        for frame in 1...30 {
            let current = mask.stencil(at: Double(frame) / 30)
            precondition(current.indices.allSatisfy { current[$0] <= previous[$0] })
            previous = current
        }
        precondition(previous.indices.allSatisfy { previous[$0] == 255 - coverage[$0] })
        let early = mask.stencil(at: 0.35)
        for top in [2, 27] {
            let center = (top + 8) * width + 37
            precondition(early[center] < 255 && early[center] < early[center + 2])
        }
        precondition(early == mask.stencil(at: 0.35))
    }

    @MainActor static func main() async throws {
        testInk()
        for ext in ["epub", "fb2"] {
            let url = URL(fileURLWithPath: "build/fixtures/Test." + ext)
            let data = try Data(contentsOf: url)
            let book = try BookText.decode(data, type: ext)
            precondition(book.title == (ext == "epub" ? "Морской ветер" : "Звёздный порт"))
            precondition(book.author == (ext == "epub" ? "Иван Синицын" : "Ирина Белова"))
            precondition(book.sections[0].contains("Старая астролябия блестела"))
            precondition(!book.sections[0].contains("Скрытый"))
            precondition(book.sections.last!.hasSuffix("курс."))
            precondition((try? BookText.decode(Data(data.prefix(20)), type: ext)) == nil)
        }
        let garbage = Data(repeating: 255, count: 65560)
        precondition((try? EPUBArchive(garbage)) == nil)
        let entity = Data("<!DOCTYPE x [<!ENTITY x 'test'>]><body>&x;</body>".utf8)
        precondition((try? BookText.decode(entity, type: "fb2")) == nil)
        let long = try BookText.decode(Data(String(repeating: "к", count: 19000).utf8), type: "txt")
        precondition(long.sections.count == 3 && long.sections.joined().count == 19000)

        let text = "Старая астролябия блестела. Секрет"
        let source = text as NSString
        let words = InkSelection.words(in: text, range: NSRange(location: 0, length: source.length)) { range in
            CGRect(x: CGFloat(range.location * 10), y: 30, width: CGFloat(range.length * 10), height: 22)
        }
        precondition(words.count == 4)
        let loop = [CGPoint(x: 67, y: 22), CGPoint(x: 174, y: 22), CGPoint(x: 174, y: 61),
                    CGPoint(x: 67, y: 61), CGPoint(x: 67, y: 22)]
        let result = try InkSelection.select(path: loop, words: words, text: text)
        precondition(result.text == "астролябия" && result.action == .explain)
        precondition(result.context == "Старая ")
        let tap = try InkSelection.select(path: [CGPoint(x: 89, y: 44)], words: words, text: text)
        precondition(tap.text == result.text)
        let line = try InkSelection.select(path: [CGPoint(x: 267, y: 55), CGPoint(x: 8, y: 54)], words: words, text: text)
        precondition(line.text == "Старая астролябия блестела" && line.action == .simplify)
        precondition((try? InkSelection.select(path: [.zero], words: words, text: text)) == nil)
        let order = Rotation.order(.gemini, enabled: true)
        precondition(order == [.gemini, .router, .groq])
        precondition(Rotation.order(.router, enabled: false) == [.router])
        precondition(!Provider.router.valid("paid"))
        let candidates = order.map {
            Inquiry(provider: $0, model: $0.defaultModel, passage: result, question: "Значение", previous: "", detailed: false)
        }
        precondition(Set(candidates.map(\.key)).count == 3)
        for inquiry in candidates {
            let req = try inquiry.request(token: "mock")
            precondition(req.url?.scheme == "https" && req.httpMethod == "POST")
            precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer mock")
            let payload = String(decoding: req.httpBody!, as: UTF8.self)
            precondition(!payload.contains("Секрет") && !payload.contains("mock"))
        }
        let answer = Data(#"{"choices":[{"message":{"content":"Значение"}}]}"#.utf8)
        let parsed = try Inquiry.parse(answer, status: 200)
        precondition(parsed == "Значение")
        do { _ = try Inquiry.parse(Data(), status: 429); fatalError() }
        catch CloudError.busy { }
        let suite = "InkMindTest." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var called: [Provider] = []
        let (used, _) = try await Rotation.run(candidates, defaults: defaults, key: { _ in "mock" }) { request, _ in
            called.append(request.provider)
            if request.provider == .gemini { throw CloudError.busy(90) }
            return "OK"
        }
        precondition(used.provider == .router && called == [.gemini, .router])
        called = []
        do {
            _ = try await Rotation.run(candidates, defaults: defaults, key: { _ in "mock" }) { request, _ in
                called.append(request.provider)
                throw CloudError.key
            }
            fatalError()
        } catch CloudError.key {}
        precondition(called == [.router])
        called = []
        do {
            _ = try await Rotation.run(candidates, defaults: defaults, key: { _ in "mock" }) { request, _ in
                called.append(request.provider)
                throw CloudError.offline
            }
            fatalError()
        } catch CloudError.offline {}
        precondition(called == [.router])
        called = []
        do {
            _ = try await Rotation.run(candidates, defaults: defaults, key: { $0 == .router ? nil : "mock" }) { request, _ in
                called.append(request.provider)
                throw CloudError.busy(30)
            }
            fatalError()
        } catch CloudError.busy {}
        precondition(called == [.groq])
        print("InkMind core tests passed")
    }
}
