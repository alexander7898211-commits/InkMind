import Foundation
import Compression

enum BookError: LocalizedError {
    case unsupported, invalid, encrypted, tooLarge, noText, missing
    var errorDescription: String? {
        switch self {
        case .unsupported: return "Выберите книгу, документ Office, изображение или текстовый файл."
        case .invalid: return "Не удалось разобрать книгу. Проверьте файл и его формат."
        case .encrypted: return "Эта книга защищена или требует пароль. Выберите доступную копию без защиты."
        case .tooLarge: return "Книга превышает лимит первой версии. Попробуйте меньший файл."
        case .noText: return "Текст не найден. Для выделения нужен текстовый слой."
        case .missing: return "Не удалось найти данные книги. Попробуйте импортировать её заново."
        }
    }
}

// Read EPUB members directly from memory. Archive paths never become filesystem paths.
struct EPUBArchive {
    private struct Entry {
        let header: Int, method: Int, compressed: Int, expanded: Int, crc: Int
    }
    private let data: Data
    private var entries: [String: Entry] = [:]
    private var remaining = 32 * 1024 * 1024

    init(_ data: Data) throws {
        self.data = data
        guard data.count >= 22 else { throw BookError.invalid }
        let offsets = stride(from: data.count - 22, through: max(0, data.count - 65557), by: -1)
        guard let end = offsets.first(where: { data.u32($0) == 0x06054b50 && $0 + 22 + data.u16($0 + 20) == data.count }),
              data.u32(end + 4) == 0 else { throw BookError.invalid }
        let count = data.u16(end + 10)
        guard count > 0, count <= 10000 else { throw BookError.tooLarge }
        var offset = data.u32(end + 16)
        guard offset + data.u32(end + 12) <= end else { throw BookError.invalid }
        for _ in 0..<count {
            guard offset + 46 <= end, data.u32(offset) == 0x02014b50 else { throw BookError.invalid }
            let length = data.u16(offset + 28)
            let next = offset + 46 + length + data.u16(offset + 30) + data.u16(offset + 32)
            guard next <= end, length < 4096,
                  let name = String(data: data[(offset + 46)..<(offset + 46 + length)], encoding: .utf8) else {
                throw BookError.invalid
            }
            if data.u16(offset + 8) & 1 != 0 { throw BookError.encrypted }
            entries[name] = Entry(header: data.u32(offset + 42), method: data.u16(offset + 10),
                                  compressed: data.u32(offset + 20), expanded: data.u32(offset + 24),
                                  crc: data.u32(offset + 16))
            offset = next
        }
    }

    var paths: [String] { Array(entries.keys) }
    mutating func read(_ name: String) throws -> Data {
        guard let entry = entries[name], entry.header + 30 <= data.count,
              data.u32(entry.header) == 0x04034b50 else { throw BookError.invalid }
        let start = entry.header + 30 + data.u16(entry.header + 26) + data.u16(entry.header + 28)
        guard start + entry.compressed <= data.count, entry.expanded > 0, entry.compressed > 0 else {
            throw BookError.invalid
        }
        guard entry.expanded <= 10 * 1024 * 1024, entry.expanded <= remaining else { throw BookError.tooLarge }
        remaining -= entry.expanded
        let result: Data
        switch entry.method {
        case 0:
            guard entry.compressed == entry.expanded else { throw BookError.invalid }
            result = data.subdata(in: start..<(start + entry.compressed))
        case 8:
            var output = Data(count: entry.expanded + 1)
            let size = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, dst.count,
                        src.bindMemory(to: UInt8.self).baseAddress!.advanced(by: start),
                        entry.compressed, nil, COMPRESSION_ZLIB)
                }
            }
            guard size == entry.expanded else { throw BookError.invalid }
            output.removeLast()
            result = output
        default: throw BookError.unsupported
        }
        guard Int(Self.checksum(result)) == entry.crc else { throw BookError.invalid }
        return result
    }

    static func checksum(_ data:Data)->UInt32 {
        var crc = UInt32.max
        for byte in data { crc = (crc >> 8) ^ Self.table[Int((crc ^ UInt32(byte)) & 255)] }
        return ~crc
    }

    private static let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xedb88320 : 0) }
        return crc
    }
}

private extension Data {
    func u16(_ i: Int) -> Int { Int(self[i]) | (Int(self[i + 1]) << 8) }
    func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }
}
