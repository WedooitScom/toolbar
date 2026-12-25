import Foundation
import Security

struct GoogleCredentials: Codable, Equatable, Sendable {
    var clientID: String
    var clientSecret: String
    var refreshToken: String?
}

protocol CredentialStore: Sendable {
    func load() throws -> GoogleCredentials?
    func save(_ credentials: GoogleCredentials) throws
}

/// Un seul élément de Trousseau regroupe les identifiants, donc une seule autorisation d'accès.
struct KeychainCredentialStore: CredentialStore {
    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: "com.nicolasdeloyer.toolbar.google",
         kSecAttrAccount: "oauth"]
    }

    func load() throws -> GoogleCredentials? {
        var item: CFTypeRef?
        let request = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw GoogleError.keychain(status) }
        return try? JSONDecoder().decode(GoogleCredentials.self, from: data)
    }

    func save(_ credentials: GoogleCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging([kSecValueData: data, kSecAttrLabel: "Toolbar – Google"]) { $1 }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw GoogleError.keychain(status) }
    }
}
