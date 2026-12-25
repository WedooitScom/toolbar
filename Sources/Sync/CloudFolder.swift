import Foundation

/// Dossier synchronisé : ~/Library/Mobile Documents/com~apple~CloudDocs/Toolbar, ou un dossier temporaire en test.
/// Toutes les lectures et écritures passent par NSFileCoordinator, comme l'exige iCloud Drive.
struct CloudFolder: Sendable {
    static let iCloudDrive = URL.libraryDirectory.appending(path: "Mobile Documents/com~apple~CloudDocs")
    static let standard = CloudFolder(url: iCloudDrive.appending(path: "Toolbar"))

    enum Read: Equatable, Sendable {
        case missing
        /// Présent dans iCloud mais pas encore sur ce Mac : le téléchargement est demandé.
        case downloading
        case data(Data)
    }

    let url: URL

    /// iCloud Drive actif sur ce Mac : son dossier existe.
    var isAvailable: Bool {
        FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path)
    }

    func file(_ name: String) -> URL { url.appending(path: name) }

    /// Fichier non téléchargé : ancien repère « .nom.icloud », ou état de téléchargement d'iCloud.
    func isDownloaded(_ name: String) -> Bool {
        let manager = FileManager.default
        if manager.fileExists(atPath: url.appending(path: ".\(name).icloud").path) { return false }
        let values = try? file(name).resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        guard values?.isUbiquitousItem == true, let status = values?.ubiquitousItemDownloadingStatus else { return true }
        return status == .current
    }

    func read(_ name: String, presenter: (any NSFilePresenter)? = nil) -> Read {
        let target = file(name)
        let manager = FileManager.default
        guard isDownloaded(name) else {
            try? manager.startDownloadingUbiquitousItem(at: target)
            return .downloading
        }
        var result = Read.missing
        var error: NSError?
        NSFileCoordinator(filePresenter: presenter).coordinate(readingItemAt: target, options: [], error: &error) { url in
            if let data = try? Data(contentsOf: url) { result = .data(data) }
        }
        return result
    }

    /// Écriture atomique coordonnée.
    func write(_ data: Data, to name: String, presenter: (any NSFilePresenter)? = nil) throws(SyncError) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw .writeFailed
        }
        var coordinationError: NSError?
        var failed = false
        NSFileCoordinator(filePresenter: presenter).coordinate(writingItemAt: file(name), options: .forReplacing, error: &coordinationError) { url in
            do { try data.write(to: url, options: .atomic) } catch { failed = true }
        }
        if failed || coordinationError != nil { throw .writeFailed }
    }

    /// Versions en conflit créées par iCloud quand deux Macs ont écrit en même temps.
    func conflicts(_ name: String) -> [NSFileVersion] {
        NSFileVersion.unresolvedConflictVersionsOfItem(at: file(name)) ?? []
    }

    func data(of version: NSFileVersion) -> Data? {
        try? Data(contentsOf: version.url)
    }

    /// Après fusion et écriture : les versions en conflit sont résolues puis retirées.
    func resolve(_ versions: [NSFileVersion], of name: String) {
        guard !versions.isEmpty else { return }
        versions.forEach { $0.isResolved = true }
        try? NSFileVersion.removeOtherVersionsOfItem(at: file(name))
    }
}

/// Signale les changements faits par d'autres Macs dans le dossier synchronisé, sans sondage.
final class CloudPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()
    private let onChange: @MainActor () -> Void

    init(folder: URL, onChange: @escaping @MainActor () -> Void) {
        presentedItemURL = folder
        self.onChange = onChange
    }

    private func notify() {
        let onChange = onChange
        Task { @MainActor in onChange() }
    }

    func presentedSubitemDidChange(at url: URL) { notify() }
    func presentedSubitemDidAppear(at url: URL) { notify() }
    func presentedItemDidChange() { notify() }
    func presentedSubitem(at url: URL, didGain version: NSFileVersion) { notify() }
}
