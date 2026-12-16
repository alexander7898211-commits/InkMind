import Foundation
import Security

enum Vault {
    static func read(_ provider:Provider)throws->String? {try readAccount(provider.rawValue)}
    static func save(_ token:String,for provider:Provider)throws {try saveAccount(token,for:provider.rawValue)}
    static func clear(_ provider:Provider)throws {try clearAccount(provider.rawValue)}
    private static func query(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.inkmind.cloud",
         kSecAttrAccount as String: service]
    }

    static func readAccount(_ provider: String) throws -> String? {
        var parameters = query(provider)
        parameters[kSecReturnData as String] = true
        parameters[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(parameters as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data,
              let value = String(data: bytes, encoding: .utf8) else { throw CloudError.secure }
        return value
    }

    static func saveAccount(_ token: String, for provider: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let params = query(provider)
        var status = SecItemUpdate(params as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(params.merging(attributes) { _, value in value } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CloudError.secure }
    }

    static func clearAccount(_ provider: String) throws {
        let status = SecItemDelete(query(provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CloudError.secure }
    }
}
