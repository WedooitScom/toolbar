import CryptoKit
import Foundation
import Security

struct Note: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var text = ""
    /// Indice dans la palette des pastilles.
    var color: Int
    /// Position dans la rangée.
    var order = 0
    var modified = Date.now
    /// Marque de suppression, conservée 30 jours pour que la synchronisation la propage. Le texte est alors vide.
    var deleted: Date?
    /// Copie créée par la synchronisation quand une note a changé sur deux Macs.
    var isConflict = false

    init(id: UUID = UUID(), text: String = "", color: Int, order: Int = 0, modified: Date = .now, deleted: Date? = nil, isConflict: Bool = false) {
        (self.id, self.text, self.color, self.order, self.modified, self.deleted, self.isConflict) = (id, text, color, order, modified, deleted, isConflict)
    }

    private enum CodingKeys: String, CodingKey { case id, text, color, order, modified, deleted, isConflict }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        color = try values.decodeIfPresent(Int.self, forKey: .color) ?? 0
        order = try values.decodeIfPresent(Int.self, forKey: .order) ?? 0
        modified = try values.decodeIfPresent(Date.self, forKey: .modified) ?? .distantPast
        deleted = try values.decodeIfPresent(Date.self, forKey: .deleted)
        isConflict = try values.decodeIfPresent(Bool.self, forKey: .isConflict) ?? false
    }
}

struct NotesDocument: Equatable, Codable, Sendable {
    /// Notes visibles, dans l'ordre de la rangée.
    var notes: [Note]
    var activeID: UUID?
    /// Notes supprimées depuis moins de 30 jours.
    var tombstones: [Note] = []
    /// Liste de tâches de Toolbar (quand Rappels n'est pas utilisé), suppressions comprises.
    var tasks: [TaskItem] = []

    init(notes: [Note], activeID: UUID? = nil, tombstones: [Note] = [], tasks: [TaskItem] = []) {
        (self.notes, self.activeID, self.tombstones, self.tasks) = (notes, activeID, tombstones, tasks)
    }

    private enum CodingKeys: String, CodingKey { case notes, activeID, tombstones, tasks }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        notes = try values.decode([Note].self, forKey: .notes)
        activeID = try values.decodeIfPresent(UUID.self, forKey: .activeID)
        tombstones = try values.decodeIfPresent([Note].self, forKey: .tombstones) ?? []
        tasks = try values.decodeIfPresent([TaskItem].self, forKey: .tasks) ?? []
    }

    /// Toutes les fiches, suppressions comprises, pour la fusion.
    var records: [Note] { notes + tombstones }
}

enum NotesError: Error, Equatable, Sendable {
    /// Fichier présent mais clé absente du Trousseau : le fichier est conservé tel quel.
    case keyMissing
    /// Déchiffrement ou lecture impossible : le fichier est conservé tel quel.
    case unreadable
    case keychain(OSStatus)
    case writeFailed

    var message: String {
        switch self {
        case .keyMissing: String(localized: "La clé des notes est introuvable dans le Trousseau. Le fichier chiffré est conservé, rien n’est écrasé.")
        case .unreadable: String(localized: "Les notes enregistrées sont illisibles. Le fichier est conservé, rien n’est écrasé.")
        case .keychain(let status): String(localized: "Trousseau indisponible (\(status)). Les notes restent en mémoire.")
        case .writeFailed: String(localized: "Enregistrement impossible. Les notes restent en mémoire.")
        }
    }
}

/// Clé de chiffrement des notes, remplacée dans les tests : aucun essai ne touche au vrai Trousseau.
protocol NotesKeyStore: Sendable {
    func load() throws(NotesError) -> SymmetricKey?
    func save(_ key: SymmetricKey) throws(NotesError)
}

/// Élément dédié, accessible seulement Mac déverrouillé, sur ce Mac, jamais synchronisé.
struct KeychainNotesKeyStore: NotesKeyStore {
    static var query: [CFString: Any] { [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "com.nicolasdeloyer.toolbar.notes",
        kSecAttrAccount: "aes-gcm-256",
        kSecAttrSynchronizable: false,
    ] }
    static var attributes: [CFString: Any] { [
        kSecAttrLabel: "Toolbar – Notes",
        kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ] }

    func load() throws(NotesError) -> SymmetricKey? {
        var item: CFTypeRef?
        let request = Self.query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data, data.count == 32 else { throw .keychain(status) }
        return SymmetricKey(data: data)
    }

    func save(_ key: SymmetricKey) throws(NotesError) {
        let data = key.withUnsafeBytes { Data($0) }
        let item = Self.query.merging(Self.attributes) { $1 }.merging([kSecValueData: data]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw .keychain(status) }
    }
}

/// Fichier chiffré des notes : AES-GCM, clé de 256 bits dans le Trousseau, 0600 dans un dossier 0700.
/// Un fichier illisible n'est jamais remplacé.
struct NotesVault: Sendable {
    static let standardFolder = URL.applicationSupportDirectory.appending(path: "com.nicolasdeloyer.toolbar/notes")

    let folder: URL
    let keys: any NotesKeyStore

    init(folder: URL = Self.standardFolder, keys: any NotesKeyStore = KeychainNotesKeyStore()) {
        (self.folder, self.keys) = (folder, keys)
    }

    var file: URL { folder.appending(path: "notes.sealed") }

    /// nil : aucun fichier, les notes commencent vides. La clé n'est pas lue dans ce cas.
    func load() throws(NotesError) -> NotesDocument? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let key = try keys.load() else { throw .keyMissing }
        do {
            let box = try AES.GCM.SealedBox(combined: try Data(contentsOf: file))
            return try JSONDecoder().decode(NotesDocument.self, from: try AES.GCM.open(box, using: key))
        } catch {
            throw .unreadable
        }
    }

    /// Une clé est créée au premier enregistrement seulement, s'il n'existe encore aucun fichier.
    func save(_ document: NotesDocument) throws(NotesError) {
        let manager = FileManager.default
        let key: SymmetricKey
        if let existing = try keys.load() {
            key = existing
        } else {
            // Un fichier sans clé ne doit pas être remplacé par un autre chiffré avec une nouvelle clé.
            guard !manager.fileExists(atPath: file.path) else { throw .keyMissing }
            key = SymmetricKey(size: .bits256)
            try keys.save(key)
        }
        do {
            let plain = try JSONEncoder().encode(document)
            guard let sealed = try AES.GCM.seal(plain, using: key).combined else { throw NotesError.writeFailed }
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            // Écriture atomique : fichier temporaire créé en 0600, puis renommé.
            let temporary = folder.appending(path: ".notes-\(UUID().uuidString)")
            guard manager.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw NotesError.writeFailed
            }
            do {
                let handle = try FileHandle(forWritingTo: temporary)
                try handle.write(contentsOf: sealed)
                try handle.synchronize()
                try handle.close()
                guard rename(temporary.path, file.path) == 0 else { throw NotesError.writeFailed }
            } catch {
                try? manager.removeItem(at: temporary)
                throw error
            }
        } catch {
            throw .writeFailed
        }
    }
}
