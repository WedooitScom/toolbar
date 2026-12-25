import Foundation
import Security

protocol LastFMStore: Sendable {
    func load() throws(LastFMError) -> LastFMCredentials?
    /// nil efface les identifiants.
    func save(_ credentials: LastFMCredentials?) throws(LastFMError)
}

/// Élément de Trousseau distinct de celui de Google.
struct KeychainLastFMStore: LastFMStore {
    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.nicolasdeloyer.toolbar.lastfm", kSecAttrAccount: "api"]
    }

    func load() throws(LastFMError) -> LastFMCredentials? {
        var item: CFTypeRef?
        let request = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw .keychain(status) }
        return try? JSONDecoder().decode(LastFMCredentials.self, from: data)
    }

    func save(_ credentials: LastFMCredentials?) throws(LastFMError) {
        guard let credentials, let data = try? JSONEncoder().encode(credentials) else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw .keychain(status) }
            return
        }
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging([kSecValueData: data, kSecAttrLabel: "Toolbar – Last.fm"]) { $1 }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw .keychain(status) }
    }
}

/// Écoutes pas encore acceptées par Last.fm. Le fichier disparaît dès que la file est vide.
struct ScrobbleQueue {
    /// Last.fm refuse les écoutes de plus de deux semaines.
    static let maximumAge: TimeInterval = 14 * 86_400
    static let file = URL.applicationSupportDirectory.appending(path: "com.nicolasdeloyer.toolbar/lastfm-queue.json")

    private(set) var items: [Scrobble]
    private let url: URL

    init(url: URL = file, now: Date = .now) {
        self.url = url
        let stored = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Scrobble].self, from: $0) } ?? []
        items = stored.filter { Double($0.timestamp) > now.timeIntervalSince1970 - Self.maximumAge }
    }

    mutating func append(_ scrobble: Scrobble) {
        items.append(scrobble)
        save()
    }

    mutating func removeFirst(_ count: Int) {
        items.removeFirst(min(count, items.count))
        save()
    }

    mutating func removeAll() {
        items = []
        save()
    }

    private func save() {
        guard !items.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(items), (try? data.write(to: url, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
