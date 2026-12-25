import CommonCrypto
import CryptoKit
import Foundation
import Security

enum SyncError: Error, Equatable, Sendable {
    /// L'authentification AES-GCM a échoué : mauvaise phrase secrète.
    case wrongPassphrase
    /// Fichier écrit par une version plus récente de Toolbar : il n'est ni lu ni remplacé.
    case futureVersion
    case corrupt
    case keychain(OSStatus)
    case derivation
    /// Le fichier synchronisé a été chiffré avec une autre phrase (changée sur un autre Mac).
    case passphraseChanged
    case writeFailed

    var message: String {
        switch self {
        case .wrongPassphrase: String(localized: "Phrase secrète incorrecte. Rien n’a été modifié.")
        case .futureVersion: String(localized: "Fichier écrit par une version plus récente de Toolbar : mettez cette app à jour. Rien n’a été modifié.")
        case .corrupt: String(localized: "Fichier synchronisé illisible. Il est conservé tel quel.")
        case .keychain(let status): String(localized: "Trousseau indisponible (\(status)).")
        case .derivation: String(localized: "Dérivation de la clé impossible.")
        case .passphraseChanged: String(localized: "La phrase secrète a été changée sur un autre Mac : saisissez la nouvelle.")
        case .writeFailed: String(localized: "Écriture dans iCloud Drive impossible.")
        }
    }
}

/// Clé dérivée de la phrase secrète, avec le sel et le nombre d'itérations qui l'ont produite.
struct SyncKey: Sendable {
    var key: SymmetricKey
    var salt: Data
    var iterations: UInt32
}

/// Format des fichiers synchronisés :
/// « TBSY » | version (1 octet) | itérations (UInt32 gros-boutiste) | sel (16 octets) | AES-GCM (nonce, texte, étiquette).
/// L'en-tête est authentifié avec le contenu.
enum SyncCrypto {
    static let iterations: UInt32 = 600_000
    static let version: UInt8 = 1
    static let magic = Data("TBSY".utf8)
    static let saltLength = 16
    static let headerLength = 4 + 1 + 4 + 16
    static let minimumPassphrase = 12

    static func randomSalt() -> Data {
        var bytes = [UInt8](repeating: 0, count: saltLength)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return status == errSecSuccess ? Data(bytes) : SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    }

    /// PBKDF2-HMAC-SHA256, 32 octets. Lent par construction : à appeler hors du fil principal.
    static func derive(passphrase: String, salt: Data, iterations: UInt32 = iterations) throws(SyncError) -> SymmetricKey {
        var derived = [UInt8](repeating: 0, count: 32)
        let password = Array(passphrase.precomposedStringWithCanonicalMapping.utf8)
        let status = password.withUnsafeBufferPointer { passwordBytes in
            salt.withUnsafeBytes { saltBytes in
                passwordBytes.withMemoryRebound(to: CChar.self) { passwordChars in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordChars.baseAddress, password.count,
                                         saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations, &derived, derived.count)
                }
            }
        }
        guard status == kCCSuccess else { throw .derivation }
        return SymmetricKey(data: derived)
    }

    static func header(salt: Data, iterations: UInt32, version: UInt8 = version) -> Data {
        var header = magic
        header.append(version)
        withUnsafeBytes(of: iterations.bigEndian) { header.append(contentsOf: $0) }
        header.append(salt)
        return header
    }

    /// Sel et itérations lus dans l'en-tête, sans déchiffrer.
    static func parameters(of data: Data) throws(SyncError) -> (salt: Data, iterations: UInt32) {
        let bytes = [UInt8](data.prefix(headerLength))
        guard bytes.count == headerLength, Data(bytes[0..<4]) == magic else { throw .corrupt }
        guard bytes[4] <= version else { throw .futureVersion }
        guard bytes[4] == version else { throw .corrupt }
        let iterations = bytes[5..<9].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard iterations > 0 else { throw .corrupt }
        return (Data(bytes[9..<headerLength]), iterations)
    }

    static func seal(_ plain: Data, with key: SyncKey) throws(SyncError) -> Data {
        let header = header(salt: key.salt, iterations: key.iterations)
        guard let sealed = try? AES.GCM.seal(plain, using: key.key, authenticating: header), let combined = sealed.combined else {
            throw .writeFailed
        }
        return header + combined
    }

    static func open(_ data: Data, with key: SyncKey) throws(SyncError) -> Data {
        let (salt, iterations) = try parameters(of: data)
        guard salt == key.salt, iterations == key.iterations else { throw .passphraseChanged }
        guard let box = try? AES.GCM.SealedBox(combined: data.dropFirst(headerLength)) else { throw .corrupt }
        guard let plain = try? AES.GCM.open(box, using: key.key, authenticating: data.prefix(headerLength)) else { throw .wrongPassphrase }
        return plain
    }
}

/// Clé dérivée gardée sur ce Mac : la phrase n'est tapée qu'une fois et n'est jamais conservée.
protocol SyncKeyStore: Sendable {
    func load() throws(SyncError) -> SyncKey?
    func save(_ key: SyncKey) throws(SyncError)
    func delete() throws(SyncError)
}

struct KeychainSyncKeyStore: SyncKeyStore {
    private struct Stored: Codable {
        var key: Data
        var salt: Data
        var iterations: UInt32
    }

    static var query: [CFString: Any] { [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "com.nicolasdeloyer.toolbar.sync",
        kSecAttrAccount: "pbkdf2-aes-gcm",
        kSecAttrSynchronizable: false,
    ] }

    func load() throws(SyncError) -> SyncKey? {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(Self.query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { throw .keychain(status) }
        return SyncKey(key: SymmetricKey(data: stored.key), salt: stored.salt, iterations: stored.iterations)
    }

    func save(_ key: SyncKey) throws(SyncError) {
        guard let data = try? JSONEncoder().encode(Stored(key: key.key.withUnsafeBytes { Data($0) }, salt: key.salt, iterations: key.iterations)) else {
            throw .keychain(errSecParam)
        }
        try delete()
        let item = Self.query.merging([
            kSecValueData: data,
            kSecAttrLabel: "Toolbar – Synchronisation",
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw .keychain(status) }
    }

    func delete() throws(SyncError) {
        let status = SecItemDelete(Self.query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw .keychain(status) }
    }
}
