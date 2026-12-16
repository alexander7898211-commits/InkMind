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
    case pair, offline, changed, denied, invalid, original, timedOut, permission, notFound, rejected, occupied
    var errorDescription:String? {
        switch self {
        case .pair:return "Связь с ПК ещё не настроена. Нажмите «Синхронизировать»."
        case .offline:return "Нет связи с ПК. Проверьте домашнюю сеть и включите обмен в InkMind для Windows."
        case .permission:return "Разрешите InkMind доступ к локальной сети в настройках iPad и повторите синхронизацию."
        case .notFound:return "Компьютер не найден. Откройте InkMind 0.5.1 или новее на ПК, включите обмен и проверьте, что оба устройства в одной домашней сети."
        case .rejected:return "Подключение не подтверждено на ПК. Повторите синхронизацию, когда будете рядом с компьютером."
        case .occupied:return "ПК уже подтверждает другое подключение. Повторите через минуту."
        case .changed:return "Книга изменилась или передана не полностью. Повторите синхронизацию."
        case .denied:return "Доступ на ПК сброшен. Отключите ПК в меню и синхронизируйте заново."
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

    // Keep the existing keychain format so previously paired iPads still work.
    var saved:String {"InkMind1|\(address)|\(pin.base64EncodedString())|\(token)"}
    init(_ stored:String) throws {
        let parts=stored.components(separatedBy:"|")
        guard parts.count==4,parts[0]=="InkMind1",let key=Data(base64Encoded:parts[2]) else{throw FamilyError.pair}
        try self.init(address:parts[1],pin:key,token:parts[3])
    }
    init(address:String,pin:Data,token:String)throws{
        guard Self.local(address),pin.count==32,let secret=Data(base64Encoded:token),
              secret.count==32,secret.base64EncodedString()==token else{throw FamilyError.pair}
        self.address=address;self.pin=pin;self.token=token
    }
    static func local(_ address:String)->Bool {
        let numbers=address.components(separatedBy:".").compactMap{UInt8($0)}
        guard numbers.count==4,numbers.map({String($0)}).joined(separator:".")==address else{return false}
        return numbers[0]==10 || (numbers[0]==172 && (16...31).contains(numbers[1])) ||
               (numbers[0]==192 && numbers[1]==168)
    }
}

struct NearbyLibrary:Identifiable,Equatable,Sendable {
    let name:String
    let address:String
    let pin:Data
    var id:String {pin.base64EncodedString()+"|"+address}
    init?(name:String,fields:[String:String]){
        guard fields["v"]=="2",let ip=fields["ip"],FamilyHost.local(ip),let hash=fields["pin"],
              hash.utf8.count==43,
              let pin=Data(base64Encoded:hash+"="),pin.count==32,pin.base64EncodedString()==hash+"=" else{return nil}
        self.name=String(name.components(separatedBy:.controlCharacters).joined().prefix(60))
        address=ip;self.pin=pin
    }
    func known(_ saved:FamilyHost)throws->FamilyHost {
        guard saved.pin==pin else{throw FamilyError.denied}
        return try FamilyHost(address:address,pin:saved.pin,token:saved.token)
    }
}

// Commit the iPad's random contribution and the observed certificate before
// receiving the PC's nonce. The short comparison is never an access token.
struct PairCheck {
    let pin:Data
    let salt:Data
    init(pin:Data, salt:Data?=nil){
        self.pin=pin
        self.salt=salt ?? SymmetricKey(size:.bits256).withUnsafeBytes{Data($0)}
    }
    private var seed:Data {Data("InkMind2".utf8)+pin+salt}
    var commitment:String {Data(SHA256.hash(data:seed)).base64EncodedString()}
    func digits(_ challenge:String)throws->String{
        guard let nonce=Data(base64Encoded:challenge),nonce.count==32 else{throw FamilyError.invalid}
        let code=SHA256.hash(data:seed+nonce).prefix(4).reduce(0){$0*256+Int($1)}%1_000_000
        return String(format:"%06d",code)
    }
}
