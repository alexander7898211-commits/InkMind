import SwiftUI
import PDFKit
import ImageIO

struct Book: Codable, Identifiable {
    var id = UUID()
    var title: String
    var author: String
    var format: String
    var count: Int
    var genre: String?
    var hasCover = false
    var lastRead: Date?
    var collection: String?
    var tags: [String]?
    var favorite: Bool?
    var catalogSource: String?
    var catalogOrigin: CatalogOrigin? { CatalogOrigin(sourceID:catalogSource) }
    var familySource:FamilySource {FamilySource(id:id,folder:folder,format:format)}
    var previewOnly: Bool { OfficeFiles.previews.contains(format.lowercased()) }
    var isPDF: Bool { format == "PDF" || OfficeFiles.images.contains(format.lowercased()) }
    var original: URL { folder.appendingPathComponent("source." + format.lowercased()) }
    var shareURL: URL { format == "PDF" ? pdf : (FileManager.default.fileExists(atPath:original.path) ? original : section(0)) }

    var folder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("InkMind", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }
    var pdf: URL { folder.appendingPathComponent("book.pdf") }
    var customCover: URL { folder.appendingPathComponent("custom-cover.jpg") }
    var displayCover: URL { FileManager.default.fileExists(atPath:customCover.path) ? customCover : preview }
    var preview: URL { folder.appendingPathComponent("cover.jpg") }
    var media: URL { folder.appendingPathComponent("media.json") }
    func illustration(_ n: Int) -> URL { folder.appendingPathComponent("picture-\(n).jpg") }
    var notesURL: URL { folder.appendingPathComponent("notes.json") }
    var positionKey: String { "place-" + id.uuidString }
    var position: Double { min(Double(count), max(0, UserDefaults.standard.double(forKey: positionKey))) }

    func section(_ index: Int) -> URL { folder.appendingPathComponent("\(index).txt") }
}

struct Note: Codable, Identifiable {
    var id = UUID()
    var key: String
    var text: String
    var question: String
    var answer: String
    var provider: String?
    var saved = false
    var date = Date()
}

private enum ShelfFiles {
    static let base = URL.applicationSupportDirectory.appendingPathComponent("InkMind", isDirectory: true)
    static let index = base.appendingPathComponent("library.json")
    static func store<T: Encodable>(_ value: T, at url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func ingest(_ input: URL) throws -> Book {
        let granted = input.startAccessingSecurityScopedResource()
        defer { if granted { input.stopAccessingSecurityScopedResource() } }
        let type = input.pathExtension.lowercased()
        let limit = (type == "pdf" ? 150 : (type == "epub" ? 64 : 16)) * 1024 * 1024
        if let size = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit {
            throw BookError.tooLarge
        }
        var book = Book(title: String(input.deletingPathExtension().lastPathComponent.prefix(250)),
                        author: "", format: type.uppercased(), count: 0)
        try FileManager.default.createDirectory(at: book.folder, withIntermediateDirectories: true)
        do {
            if type != "pdf" { try FileManager.default.copyItem(at:input,to:book.original) }
            if book.previewOnly {
                book.count = 1
                return book
            }
            if book.isPDF {
                if type == "pdf" { try FileManager.default.copyItem(at: input, to: book.pdf) }
                else {
                    let opts = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                kCGImageSourceCreateThumbnailWithTransform:true,
                                kCGImageSourceThumbnailMaxPixelSize:3500] as CFDictionary
                    guard let image = CGImageSourceCreateWithURL(input as CFURL,nil),
                          let cg = CGImageSourceCreateThumbnailAtIndex(image,0,opts),
                          let page = PDFPage(image:UIImage(cgImage:cg)) else { throw BookError.invalid }
                    let file = PDFDocument()
                    file.insert(page,at:0)
                    guard file.write(to:book.pdf) else { throw BookError.invalid }
                }
                guard let document = PDFDocument(url: book.pdf), !document.isLocked else { throw BookError.encrypted }
                guard document.pageCount > 0 else { throw BookError.invalid }
                book.count = document.pageCount
                let info = document.documentAttributes
                if let title = info?[PDFDocumentAttribute.titleAttribute] as? String, !title.isEmpty {
                    book.title = String(title.prefix(250))
                }
                book.author = String((info?[PDFDocumentAttribute.authorAttribute] as? String ?? "").prefix(200))
                if let jpg = document.page(at: 0)?.thumbnail(of: CGSize(width: 260, height: 360), for: .cropBox)
                    .jpegData(compressionQuality: 0.8) {
                    try jpg.write(to: book.preview)
                    book.hasCover = true
                }
            } else {
                let data = try Data(contentsOf: input, options: .mappedIfSafe)
                guard data.count <= limit else { throw BookError.tooLarge }
                var parsed = BookText()
                if type == "rtf" {
                    let string = try NSAttributedString(data:data,options:[.documentType:NSAttributedString.DocumentType.rtf],documentAttributes:nil).string
                    try parsed.append(string)
                    guard !parsed.sections.isEmpty else { throw BookError.noText }
                } else { parsed = try OfficeFiles.decode(data,type:type) }
                if !parsed.title.isEmpty { book.title = parsed.title }
                book.author = parsed.author
                book.genre = parsed.genre
                book.count = parsed.sections.count
                var media = parsed.media
                media.pictures = []
                var space = 40 * 1024 * 1024
                for n in parsed.media.pictures {
                    guard space > 0 else { break }
                    guard let bytes = parsed.images[n], let jpg = autoreleasepool(invoking: { () -> Data? in
                        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
                        let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: 2400] as CFDictionary
                        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts) else { return nil }
                        return UIImage(cgImage: image).jpegData(compressionQuality: 0.9)
                    }), jpg.count <= space else { continue }
                    try jpg.write(to: book.illustration(n), options: .completeFileProtection)
                    media.pictures.append(n)
                    space -= jpg.count
                }
                try store(media, at: book.media)
                for (i, section) in parsed.sections.enumerated() {
                    try section.write(to: book.section(i), atomically: true, encoding: .utf8)
                }
                if let image = parsed.cover, let source = CGImageSourceCreateWithData(image as CFData, nil) {
                    let settings = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                    kCGImageSourceThumbnailMaxPixelSize: 480] as CFDictionary
                    if let small = CGImageSourceCreateThumbnailAtIndex(source, 0, settings),
                       let jpg = UIImage(cgImage: small).jpegData(compressionQuality: 0.85) {
                        try jpg.write(to: book.preview)
                        book.hasCover = true
                    }
                }
            }
            return book
        } catch {
            try? FileManager.default.removeItem(at: book.folder)
            throw error
        }
    }

    static func sample() throws -> Book {
        let book = Book(title: "Смотритель приливов", author: "Рассказ для знакомства с InkMind",
                        format: "TXT", count: 2)
        try FileManager.default.createDirectory(at: book.folder, withIntermediateDirectories: true)
        try """
        Смотритель приливов

        На рассвете море отступило так далеко, что из воды показалась старая мостовая. Между камнями поблёскивали лужицы. В одной из них лежала медная астролябия.

        Лида нашла её на пути к маяку. Ещё вчера на этом месте рыбаки ставили сети, а сегодня можно было пройти пешком до самого острова. Только следов на мокром песке почему-то не оставалось.

        Девушка протёрла стекло рукавом. На ободке тонкой вязью были выведены имена звёзд, и одна из них, самая маленькая, двигалась.

        — Не опоздай к приливу, — сказал за её спиной смотритель.

        Лида оглянулась. Старик стоял по щиколотку в воде, держа в руках башмаки. За его спиной, там, где утром ещё был берег, медленно поднимался туман.

        — А когда он будет?

        — Это уж как ты выставишь.
        """.write(to: book.section(0), atomically: true, encoding: .utf8)
        try """
        Полярная звезда

        Она повернула кольцо на одно деление. Туман расступился, и на мгновение Лида увидела весь залив с высоты птичьего полёта. Мостовая походила на стрелку огромных часов.

        Теперь она заметила и вторую стрелку. Ту, что медленно скользила вдоль берега, задевая тенью крыши домов. На самом её острие горел огонёк маяка.

        Лида положила астролябию обратно в лужицу и пошла домой. Под ногами, один за другим, проступали следы.

        На следующее утро море было на месте.
        """.write(to: book.section(1), atomically: true, encoding: .utf8)
        return book
    }
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var books: [Book] = []
    @Published var importing = false
    @Published var importStatus = ""
    private var queue: [(URL,String)] = []
    @Published var error: String?
    private var canWrite = true

    init() {
        do {
            if FileManager.default.fileExists(atPath: ShelfFiles.index.path) {
                books = try JSONDecoder().decode([Book].self, from: Data(contentsOf: ShelfFiles.index))
            } else {
                books = [try ShelfFiles.sample()]
                try ShelfFiles.store(books, at: ShelfFiles.index)
            }
        } catch {
            canWrite = false
            self.error = "Не удалось открыть библиотеку. Данные не перезаписаны. " + error.localizedDescription
        }
    }

    private func replace(_ list: [Book]) throws {
        guard canWrite else { throw BookError.missing }
        try ShelfFiles.store(list, at: ShelfFiles.index)
        books = list
    }

    // A converted edition gets a fresh ID. Its source, reading history and annotations stay intact.
    func addConverted(_ url:URL,original:Book) async throws ->Book {
        guard canWrite,original.format=="PDF",url.pathExtension=="epub" else{throw BookError.invalid}
        var book=try await Task.detached(priority:.utility){try ShelfFiles.ingest(url)}.value
        do {
            let source=books.first{$0.id==original.id} ?? original
            book.collection=source.collection;book.tags=source.tags;book.genre=source.genre
            book.favorite=source.favorite
            try replace([book]+books)
            return book
        } catch {
            try? FileManager.default.removeItem(at:book.folder)
            throw error
        }
    }

    func addClassic(_ item: Classic, text: String, cover: Data?) async throws {
        guard canWrite else { throw BookError.missing }
        guard !books.contains(where:{ $0.catalogSource == item.sourceID }) else { return }
        let job = Task.detached(priority:.userInitiated) { () throws -> Book in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:folder) }
            let epub = try item.makeEPUB(text,cover:cover,folder:folder)
            try Task.checkCancellation()
            return try ShelfFiles.ingest(epub)
        }
        var book = try await withTaskCancellationHandler(operation:{ try await job.value },onCancel:{ job.cancel() })
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at:book.folder) } }
        try Task.checkCancellation()
        guard !books.contains(where:{ $0.catalogSource == item.sourceID }) else { return }
        book.catalogSource = item.sourceID
        book.genre = item.genre
        try replace([book] + books)
        committed = true
    }

    func addOPDS(_ item: OPDSBook, file: URL, cover: Data?) async throws {
        guard canWrite else { throw BookError.missing }
        guard !books.contains(where:{ $0.catalogSource == item.sourceID }) else { return }
        let job = Task.detached(priority:.userInitiated) { () throws -> Book in
            try Task.checkCancellation()
            var book = try ShelfFiles.ingest(file)
            book.title = String(item.title.prefix(250))
            if !item.author.isEmpty { book.author = String(item.author.prefix(200)) }
            if !item.genre.isEmpty { book.genre = item.genre }
            book.catalogSource = item.sourceID
            if !book.hasCover, let cover,
               (try? cover.write(to:book.preview,options:[.atomic,.completeFileProtection])) != nil {
                book.hasCover = true
            }
            return book
        }
        let book = try await withTaskCancellationHandler(operation:{ try await job.value },onCancel:{ job.cancel() })
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at:book.folder) } }
        try Task.checkCancellation()
        guard !books.contains(where:{ $0.catalogSource == item.sourceID }) else { return }
        try replace([book] + books)
        committed = true
    }

    func add(_ urls: [URL],collection:String="") async {
        guard canWrite else { return }
        queue.append(contentsOf: urls.filter(\.isFileURL).map{($0,collection)})
        guard !importing else { return }
        importing = true
        var failed = [String]()
        var done = 0
        while !queue.isEmpty {
            let (url,destination) = queue.removeFirst()
            done += 1
            importStatus = "Добавляю \(done) из \(done + queue.count)"
            do {
                guard OfficeFiles.supported.contains(url.pathExtension.lowercased()) else {
                    throw BookError.unsupported
                }
                var item = try await Task.detached(priority: .userInitiated) { try ShelfFiles.ingest(url) }.value
                if !destination.isEmpty {item.collection=destination}
                do { try replace([item] + books) }
                catch {
                    try? FileManager.default.removeItem(at: item.folder)
                    throw error
                }
            } catch { failed.append(url.lastPathComponent + " — " + error.localizedDescription) }
        }
        importing = false
        if !failed.isEmpty { error = failed.prefix(6).joined(separator: "\n") }
    }

    // A transfer can only create a local book. Keep the existing UUID for
    // older text imports which did not yet retain the original in 0.3.
    func receiveFamily(_ url:URL) async throws -> Book {
        guard canWrite,!importing else {throw BookError.missing}
        let snapshot=books
        let result=try await Task.detached(priority:.utility){ () throws -> (Book,Book?) in
            let item=try ShelfFiles.ingest(url)
            if ["TXT","EPUB","FB2"].contains(item.format) {
                for prior in snapshot where prior.format==item.format && prior.count==item.count && prior.familySource.file==nil {
                    let identical=(0..<item.count).allSatisfy{ n in
                        FileManager.default.contentsEqual(atPath:prior.section(n).path,andPath:item.section(n).path)
                    }
                    if identical {return (item,prior)}
                }
            }
            return (item,nil)
        }.value
        let item=result.0
        if let prior=result.1,let match=books.first(where:{$0.id==prior.id}) {
            do {
                try FileManager.default.copyItem(at:item.original,to:prior.original)
                try? FileManager.default.removeItem(at:item.folder)
                return match
            } catch {
                try? FileManager.default.removeItem(at:item.folder)
                throw error
            }
        }
        do { try replace(books+[item]);return item }
        catch {try? FileManager.default.removeItem(at:item.folder);throw error}
    }

    func restoreBooks(_ incoming:[Book],from stage:URL)throws->Int {
        guard !importing,canWrite,Set(incoming.map(\.id)).count == incoming.count else{throw BookError.invalid}
        let fm=FileManager.default
        let fresh=incoming.filter{entry in !books.contains{$0.id==entry.id}}
        var moved=[URL]()
        do {
            for item in fresh {
                guard OfficeFiles.supported.contains(item.format.lowercased()),(1...50000).contains(item.count) else {throw BookError.invalid}
                try fm.moveItem(at:stage.appendingPathComponent(item.id.uuidString),to:item.folder)
                moved.append(item.folder)
            }
            try replace(books+fresh)
        }catch{
            for url in moved {try? fm.moveItem(at:url,to:stage.appendingPathComponent(url.lastPathComponent))}
            throw error
        }
        return fresh.count
    }

    func updateDetails(_ book: Book) {
        guard let i = books.firstIndex(where: { $0.id == book.id }) else { return }
        var copy = books
        copy[i].author = book.author
        copy[i].genre = book.genre
        let name = book.collection?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        copy[i].collection = name.isEmpty ? nil : name
        copy[i].tags = book.tags
        copy[i].favorite = book.favorite
        do { try replace(copy) } catch { self.error = error.localizedDescription }
    }

    func opened(_ book: Book) {
        var updated = book
        updated.lastRead = Date()
        do { try replace([updated] + books.filter { $0.id != book.id }) }
        catch { self.error = error.localizedDescription }
    }

    func remove(_ book: Book) {
        do {
            try replace(books.filter { $0.id != book.id })
            UserDefaults.standard.removeObject(forKey: book.positionKey)
            UserDefaults.standard.removeObject(forKey: book.positionKey + ".line")
            try FileManager.default.removeItem(at: book.folder)
        } catch { self.error = error.localizedDescription }
    }
}

@MainActor
final class Notebook: ObservableObject {
    let book: Book
    @Published private(set) var entries: [Note] = []
    @Published var error: String?
    private let file: URL
    private var canWrite = true

    init(book: Book) {
        self.book = book
        file = book.notesURL
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { entries = try JSONDecoder().decode([Note].self, from: Data(contentsOf: file)) }
        catch {
            canWrite = false
            self.error = "Не удалось открыть историю. Существующие записи сохранены."
        }
    }

    func update(_ note: Note) {
        guard canWrite else { return }
        var list = entries
        if let i = list.firstIndex(where: { $0.id == note.id }) { list[i] = note }
        else { list.insert(note, at: 0) }
        var recent = 0
        list = list.filter { item in
            if item.saved { return true }
            recent += 1
            return recent <= 150
        }
        do { try ShelfFiles.store(list, at: file); entries = list }
        catch { self.error = error.localizedDescription }
    }
}
