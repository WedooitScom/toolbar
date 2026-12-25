import AppKit
import Observation

/// Historique des 20 dernières copies. En mémoire seulement, sauf si « Conserver après redémarrage » est activé.
@MainActor @Observable
final class ClipboardStore {
    static let capacity = 20
    /// Marque des copies faites par Toolbar : elles ne reviennent pas dans l'historique.
    nonisolated static let ownType = NSPasteboard.PasteboardType("com.nicolasdeloyer.toolbar.copy")
    static let persistKey = "clipboard.persist"
    static let excludedKey = "clipboard.excluded"
    static let pausedKey = "clipboard.paused"

    private(set) var items: [ClipboardItem] = []
    /// Dernier élément recopié, pour la confirmation « Copié ».
    private(set) var copiedID: UUID?
    var isPaused: Bool { didSet { defaults.set(isPaused, forKey: Self.pausedKey) } }
    var persists: Bool {
        didSet {
            guard persists != oldValue else { return }
            defaults.set(persists, forKey: Self.persistKey)
            // Désactivé : tout ce qui était sur le disque disparaît.
            if persists { save() } else { storage?.erase() }
        }
    }
    var excluded: [String] { didSet { defaults.set(excluded, forKey: Self.excludedKey) } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storage: ClipboardStorage?
    @ObservationIgnored private var copiedTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, storage: ClipboardStorage? = .standard) {
        self.defaults = defaults
        self.storage = storage
        isPaused = defaults.object(forKey: Self.pausedKey) as? Bool ?? false
        excluded = defaults.stringArray(forKey: Self.excludedKey) ?? []
        persists = defaults.object(forKey: Self.persistKey) as? Bool ?? false
        if persists { items = storage?.load() ?? [] }
    }

    /// Lit le presse-papiers après un changement. Rien n'est lu s'il est ignoré.
    /// `frontApp` : identifiant et nom de l'app au premier plan, à qui la copie est attribuée.
    func capture(from pasteboard: NSPasteboard, frontApp: (id: String?, name: String?), now: Date = .now) {
        guard !isPaused,
              !ClipboardFilter.isIgnored(types: pasteboard.types ?? [], frontApp: frontApp.id, excluded: Set(excluded)),
              let content = ClipboardFilter.content(of: pasteboard) else { return }
        add(content, source: frontApp.name, now: now)
    }

    /// Une copie identique remonte en tête. Les éléments épinglés ne sont jamais évincés.
    func add(_ content: ClipboardItem.Content, source: String?, now: Date = .now) {
        var item = ClipboardItem(content: content, source: source, date: now)
        if let index = items.firstIndex(where: { $0.isSame(as: content) }) {
            item.isPinned = items[index].isPinned
            item.id = items[index].id
            items.remove(at: index)
        }
        items.insert(item, at: 0)
        while items.count > Self.capacity, let last = items.lastIndex(where: { !$0.isPinned }) {
            items.remove(at: last)
        }
        save()
    }

    func togglePin(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isPinned.toggle()
        save()
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    func clear() {
        items = []
        save()
    }

    /// Recopie l'élément, marqué comme venant de Toolbar. Le coller exigerait l'autorisation Accessibilité.
    func copy(_ id: UUID, to pasteboard: NSPasteboard) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        pasteboard.clearContents()
        switch item.content {
        case .text(let text):
            pasteboard.declareTypes([.string, Self.ownType], owner: nil)
            pasteboard.setString(text, forType: .string)
        case .image(let data, let type, _):
            let type = NSPasteboard.PasteboardType(type)
            pasteboard.declareTypes([type, Self.ownType], owner: nil)
            pasteboard.setData(data, forType: type)
        case .files(let urls):
            pasteboard.writeObjects(urls as [NSURL])
            pasteboard.addTypes([Self.ownType], owner: nil)
        }
        pasteboard.setData(Data(), forType: Self.ownType)
        copiedID = id
        copiedTask?.cancel()
        copiedTask = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            self?.copiedID = nil
        }
    }

    private func save() {
        guard persists else { return }
        storage?.save(items)
    }
}

/// Fichier de l'historique conservé, lisible par l'utilisateur seul et chiffré quand le Mac est verrouillé.
struct ClipboardStorage: Sendable {
    let file: URL

    /// Dossier propre, effacé en entier quand l'option est désactivée.
    static let standard: ClipboardStorage? = ClipboardStorage(
        file: URL.applicationSupportDirectory.appending(path: "com.nicolasdeloyer.toolbar/clipboard/history.json"))

    func load() -> [ClipboardItem] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([ClipboardItem].self, from: data)) ?? []
    }

    func save(_ items: [ClipboardItem]) {
        let folder = file.deletingLastPathComponent()
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            // Créé d'emblée en 0600, puis réécrit sur place : le contenu n'existe jamais avec d'autres droits.
            if !manager.fileExists(atPath: file.path) {
                guard manager.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return }
            }
            try JSONEncoder().encode(items).write(to: file, options: [.completeFileProtection])
        } catch {
            // Rien dans les logs : le contenu pourrait y apparaître. L'historique reste en mémoire.
        }
    }

    func erase() {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
}
