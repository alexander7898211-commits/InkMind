import Foundation
import CryptoKit

// There is no network representation for a Book. Only its immutable source is eligible.
struct FamilySource {
    let id: UUID
    let folder: URL
    let format: String
    var file: URL? {
        let type = format.lowercased()
        guard OfficeFiles.supported.contains(type) else { return nil }
        let url = folder.appendingPathComponent(type == "pdf" ? "book.pdf" : "source." + type)
        guard let meta = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
              meta.isRegularFile == true, meta.isSymbolicLink != true else { return nil }
        return url
    }
    static func safeTitle(_ title: String) -> String {
        let forbidden = CharacterSet(charactersIn:"/\\:*?\"<>|").union(.controlCharacters)
        let cleaned = title.components(separatedBy:forbidden).joined(separator:" ")
            .trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:".")))
        var result = ""
        for character in cleaned.prefix(90) {
            if result.utf8.count + character.utf8.count > 180 { break }
            result.append(character)
        }
        return result.isEmpty ? "Книга" : result
    }
    func describe(_ title:String) throws -> FamilyEntry {
        guard let file else { throw FamilyError.original }
        let size = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        let name = Self.safeTitle(title) + "." + format.lowercased()
        let result = FamilyEntry(hash:try Self.digest(file),name:name,size:size)
        guard result.valid else {throw BookError.tooLarge}
        return result
    }
    static func digest(_ url:URL) throws -> String {
        let file = try FileHandle(forReadingFrom:url)
        defer {try? file.close()}
        var hash = SHA256()
        while let block = try file.read(upToCount:512*1024),!block.isEmpty {hash.update(data:block)}
        return hex(hash.finalize())
    }
    static func hex(_ digest:SHA256.Digest)->String {
        digest.map {String(format:"%02x",$0)}.joined()
    }
    // Hash only candidates of the same format and length. Identical filenames
    // are not enough to attach existing reading notes to another edition.
    static func match(_ entries:[FamilyEntry], in library:[FamilySource])->[String:UUID] {
        let target = Set(entries.map(\.hash))
        let possible = Set(entries.map { $0.ext + "." + String($0.size) })
        var found = [String:UUID]()
        for book in library {
            if found.count == target.count {break}
            guard let url=book.file,let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                  possible.contains(book.format.lowercased()+"."+String(size)),
                  let hash=try? digest(url),target.contains(hash),found[hash]==nil else{continue}
            found[hash]=book.id
        }
        return found
    }
}
struct FamilyEntry: Codable, Identifiable {
    let hash: String
    let name: String
    let size: Int
    var id:String {hash}
    var ext:String {(name as NSString).pathExtension.lowercased()}
    var title:String {(name as NSString).deletingPathExtension}
    var valid: Bool {
        guard hash.utf8.count==64,hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              name.utf8.count<=250,!name.hasPrefix("."),!name.contains("/"),!name.contains("\\"),
              name.rangeOfCharacter(from:.controlCharacters)==nil,OfficeFiles.supported.contains(ext) else {return false}
        let limit=(ext=="pdf" ? 150 : ext=="epub" ? 64 : 16)*1024*1024
        return size>0 && size<=limit
    }
}

enum FamilyError: LocalizedError {
    case pair, offline, changed, denied, invalid, original, timedOut
    var errorDescription:String? {
        switch self {
        case .pair:return "Нужен QR-код из окна «Подключить iPad» на компьютере."
        case .offline:return "Нет связи с ПК. Проверьте домашнюю сеть, доступ к локальной сети и кнопку «Включить обмен» на ПК. Если адрес изменился, отсканируйте QR-код снова."
        case .changed:return "Книга изменилась или передана не полностью. Повторите синхронизацию."
        case .denied:return "ПК отклонил запрос. Проверьте код подключения и доступ к библиотеке."
        case .invalid:return "Некорректный ответ компьютера."
        case .original:return "У книги нет сохранённого оригинала. Добавьте исходный файл на ПК."
        case .timedOut:return "Время ожидания истекло. Проверьте, включён ли обмен на ПК."
        }
    }
}

struct FamilyHost {
    let address:String
    let pin:Data
    let token:String
    init(_ qr:String) throws {
        let parts=qr.trimmingCharacters(in:.whitespacesAndNewlines).components(separatedBy:"|")
        guard parts.count==4,parts[0]=="InkMind1",let key=Data(base64Encoded:parts[2]),key.count==32,
              let secret=Data(base64Encoded:parts[3]),secret.count==32 else {throw FamilyError.pair}
        let numbers=parts[1].components(separatedBy:".").compactMap{ UInt8($0) }
        guard numbers.count==4,numbers.map({String($0)}).joined(separator:".")==parts[1],
              numbers[0]==10 || (numbers[0]==172 && (16...31).contains(numbers[1])) ||
              (numbers[0]==192 && numbers[1]==168) else { throw FamilyError.pair }
        address=parts[1];pin=key;token=parts[3]
    }
}
