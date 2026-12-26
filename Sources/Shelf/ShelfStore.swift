import AppKit
import Observation
import UniformTypeIdentifiers

/// Un fichier ou un dossier posé sur l'étagère. Seule son adresse est gardée, jamais une copie.
struct ShelfItem: Identifiable, Equatable, Codable, Sendable {
    /// État du fichier à la dernière vérification.
    enum Status: Equatable, Sendable {
        case file(size: Int64)
        /// Dossier ou paquet (app, document Keynote…), avec le type donné par le Finder.
        case folder(kind: String?)
        /// Déplacé, renommé ou supprimé depuis son dépôt.
        case missing
    }

    var id = UUID()
    var url: URL
    var added: Date

    var name: String { url.lastPathComponent }

    /// Lit le disque : à appeler hors du rendu.
    static func status(of url: URL) -> Status {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return .missing }
        var url = url
        url.removeAllCachedResourceValues()
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileSizeKey, .localizedTypeDescriptionKey])
        if isDirectory.boolValue { return .folder(kind: values?.localizedTypeDescription) }
        return .file(size: Int64(values?.totalFileSize ?? values?.fileSize ?? 0))
    }
}

/// Étagère à fichiers : on y dépose des fichiers, on les reprend dans une autre app.
/// Propre à ce Mac et conservée après une relance, dans un fichier local (jamais iCloud).
@MainActor @Observable
final class ShelfStore {
    static let removesAfterDropKey = "shelf.removeAfterDrop"

    /// Du plus récent au plus ancien.
    private(set) var items: [ShelfItem] = []
    /// État de chaque élément à la dernière vérification (`refresh`).
    private(set) var statuses: [UUID: ShelfItem.Status] = [:]
    /// Retire un élément une fois déposé dans une autre app. Désactivé par défaut.
    var removesAfterDrop: Bool { didSet { defaults.set(removesAfterDrop, forKey: Self.removesAfterDropKey) } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storage: ShelfStorage?

    init(defaults: UserDefaults = .standard, storage: ShelfStorage? = .standard) {
        self.defaults = defaults
        self.storage = storage
        removesAfterDrop = defaults.object(forKey: Self.removesAfterDropKey) as? Bool ?? false
        items = storage?.load() ?? []
        refresh()
    }

    func status(of id: UUID) -> ShelfItem.Status { statuses[id] ?? .missing }

    /// Ajoute en tête, dans l'ordre du dépôt. Un élément déjà présent remonte en tête au lieu d'être doublé ;
    /// un fichier introuvable ou une adresse qui n'est pas un fichier est ignoré. Renvoie le nombre d'éléments déposés.
    @discardableResult
    func add(_ urls: [URL], now: Date = .now) -> Int {
        var seen = Set<String>()
        let urls = urls.compactMap(Self.normalized).filter { seen.insert($0.path).inserted && FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return 0 }
        for url in urls.reversed() {
            var item = ShelfItem(url: url, added: now)
            if let index = items.firstIndex(where: { $0.url.path == url.path }) {
                item.id = items[index].id
                items.remove(at: index)
            }
            items.insert(item, at: 0)
        }
        save()
        refresh()
        return urls.count
    }

    /// Retire de l'étagère. Le fichier lui-même n'est jamais touché.
    func remove(_ ids: some Collection<UUID>) {
        let ids = Set(ids)
        items.removeAll { ids.contains($0.id) }
        statuses = statuses.filter { !ids.contains($0.key) }
        save()
    }

    func remove(_ id: UUID) { remove([id]) }

    func removeAll() {
        items = []
        statuses = [:]
        save()
    }

    /// Relit l'état des fichiers : à l'ouverture du volet, après un dépôt ou un glisser.
    func refresh() {
        statuses = Dictionary(uniqueKeysWithValues: items.map { ($0.id, ShelfItem.status(of: $0.url)) })
    }

    /// Adresses à faire glisser, dans l'ordre de la liste, sans les fichiers introuvables.
    func draggableURLs(for ids: Set<UUID>) -> [(id: UUID, url: URL)] {
        items.filter { ids.contains($0.id) && status(of: $0.id) != .missing }.map { ($0.id, $0.url) }
    }

    /// Fin d'un glisser vers une autre app : retire les éléments déposés si l'option est activée.
    func dropped(_ ids: [UUID], operation: NSDragOperation) {
        if removesAfterDrop, !operation.isEmpty { remove(ids) }
        // L'app qui a reçu le fichier a pu le déplacer.
        refresh()
    }

    /// Adresse de fichier lisible : une référence (`/.file/id=…`) devient un chemin.
    private static func normalized(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let url = (url as NSURL).isFileReferenceURL() ? (url as NSURL).filePathURL ?? url : url
        return url.standardizedFileURL
    }

    private func save() {
        storage?.save(items)
    }
}

/// Fichier de l'étagère, lisible par l'utilisateur seul : les chemins disent beaucoup des dossiers.
struct ShelfStorage: Sendable {
    let file: URL

    static let standard: ShelfStorage? = ShelfStorage(
        file: URL.applicationSupportDirectory.appending(path: "com.nicolasdeloyer.toolbar/shelf.json"))

    func load() -> [ShelfItem] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([ShelfItem].self, from: data)) ?? []
    }

    func save(_ items: [ShelfItem]) {
        let manager = FileManager.default
        do {
            guard !items.isEmpty else {
                // Étagère vide : aucun fichier.
                if manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
                return
            }
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Créé d'emblée en 0600, puis réécrit sur place : le contenu n'existe jamais avec d'autres droits.
            if !manager.fileExists(atPath: file.path) {
                guard manager.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return }
            }
            try JSONEncoder().encode(items).write(to: file)
        } catch {
            // L'étagère reste en mémoire jusqu'au prochain enregistrement.
        }
    }
}

/// Lecture des fichiers glissés, quelle que soit la cible du dépôt.
enum ShelfDrop {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL]

    static func hasFiles(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    static func urls(from pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    /// Dépôt SwiftUI : les adresses arrivent séparément, puis sont remises ensemble, dans l'ordre du dépôt.
    @MainActor static func load(_ providers: [NSItemProvider], then deliver: @escaping @MainActor @Sendable ([URL]) -> Void) {
        let providers = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !providers.isEmpty else { return }
        let results = Results(count: providers.count, deliver: deliver)
        for (index, provider) in providers.enumerated() {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                Task { @MainActor in results.set(index, url) }
            }
        }
    }

    @MainActor private final class Results {
        private var urls: [URL?]
        private var remaining: Int
        private let deliver: @MainActor ([URL]) -> Void

        init(count: Int, deliver: @escaping @MainActor ([URL]) -> Void) {
            (urls, remaining, self.deliver) = (Array(repeating: nil, count: count), count, deliver)
        }

        func set(_ index: Int, _ url: URL?) {
            urls[index] = url
            remaining -= 1
            if remaining == 0 { deliver(urls.compactMap(\.self)) }
        }
    }

    /// Une référence, pas un déplacement : la copie d'abord, sinon un lien.
    static func operation(for mask: NSDragOperation) -> NSDragOperation {
        if mask.contains(.copy) { return .copy }
        if mask.contains(.link) { return .link }
        return mask.contains(.generic) ? .generic : []
    }
}
