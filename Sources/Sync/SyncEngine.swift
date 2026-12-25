import AppKit
import Observation

/// Ce que la synchronisation lit et écrit sur ce Mac, en dehors des notes : préférences et connexions.
@MainActor
protocol SyncedValues: AnyObject {
    /// Valeurs actuelles des clés gérées ici, nil si absentes. `secrets` : connexions comprises (lecture du Trousseau).
    func values(secrets: Bool) -> [String: Data?]
    func apply(_ values: [String: Data?])
}

/// État local de la synchronisation : empreintes et dates, jamais de contenu ni de secret.
struct SyncState: Codable, Equatable, Sendable {
    var notesBase: [UUID: Date] = [:]
    var tasksBase: [String: Date] = [:]

    init() {}

    private enum CodingKeys: String, CodingKey { case notesBase, tasksBase, settingsBase, stamps }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        notesBase = try values.decodeIfPresent([UUID: Date].self, forKey: .notesBase) ?? [:]
        tasksBase = try values.decodeIfPresent([String: Date].self, forKey: .tasksBase) ?? [:]
        settingsBase = try values.decodeIfPresent([String: Data?].self, forKey: .settingsBase) ?? [:]
        stamps = try values.decodeIfPresent([String: Date].self, forKey: .stamps) ?? [:]
    }
    var settingsBase: [String: Data?] = [:]
    var stamps: [String: Date] = [:]
}

/// Synchronisation chiffrée des notes et des réglages par iCloud Drive, avec une phrase secrète.
@MainActor @Observable
final class SyncEngine {
    enum Status: Equatable, Sendable {
        case off
        case noICloud
        case needsPassphrase(String?)
        case waiting
        case syncing
        case upToDate(Date)
        case failed(String)
    }

    static let notesFile = "notes.toolbar"
    static let settingsFile = "settings.toolbar"
    static let enabledKey = "sync.enabled"
    static let machineKey = "sync.machineID"

    private(set) var status = Status.off
    private(set) var isBusy = false
    private(set) var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }
    var isICloudAvailable: Bool { folder.isAvailable }
    var needsPassphrase: Bool { if case .needsPassphrase = status { true } else { false } }
    /// Déclarations « en cours » KEF de tous les Macs, d'après le dernier fichier lu.
    private(set) var claims: [String: KefClaim] = [:]
    let machine: String

    @ObservationIgnored private let folder: CloudFolder
    @ObservationIgnored private let keys: any SyncKeyStore
    @ObservationIgnored private let notes: NotesModel
    @ObservationIgnored private weak var synced: (any SyncedValues)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let stateFile: URL
    @ObservationIgnored private let iterations: UInt32
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored var isEditing: () -> Bool = { false }
    @ObservationIgnored private var state: SyncState
    @ObservationIgnored private var observed: [String: Data?]?
    @ObservationIgnored private var isApplying = false
    /// Première synchronisation après l'activation : la note vide créée d'office ici n'est pas envoyée aux autres Macs.
    @ObservationIgnored private var isFirstSync = false
    @ObservationIgnored private var ownClaim: KefClaim?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var presenter: CloudPresenter?
    @ObservationIgnored private var observers: [(NotificationCenter, any NSObjectProtocol)] = []

    init(folder: CloudFolder = .standard, keys: any SyncKeyStore = KeychainSyncKeyStore(), notes: NotesModel, synced: any SyncedValues,
         defaults: UserDefaults = .standard,
         stateFile: URL = URL.applicationSupportDirectory.appending(path: "com.nicolasdeloyer.toolbar/sync-state.json"),
         iterations: UInt32 = SyncCrypto.iterations, clock: @escaping () -> Date = { .now }) {
        (self.folder, self.keys, self.notes, self.synced, self.defaults) = (folder, keys, notes, synced, defaults)
        (self.stateFile, self.iterations, self.clock) = (stateFile, iterations, clock)
        if let id = defaults.string(forKey: Self.machineKey) {
            machine = id
        } else {
            machine = UUID().uuidString
            defaults.set(machine, forKey: Self.machineKey)
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        state = (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode(SyncState.self, from: $0) } ?? SyncState()
        status = isEnabled ? .syncing : .off
        notes.onChange = { [weak self] in self?.schedule(after: .seconds(2)) }
    }

    var claimKey: String { SyncedSettings.claimPrefix + machine }

    // MARK: - Déclencheurs

    /// Dossier surveillé, réveil, réglages modifiés. Rien n'est sondé.
    func start() {
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        observers = [
            (center, center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.localValuesChanged() }
            }),
            (workspace, workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule(after: .seconds(5)) }
            }),
        ]
        watch()
        schedule(after: .zero)
    }

    private func watch() {
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
        presenter = nil
        guard isEnabled else { return }
        let presenter = CloudPresenter(folder: folder.url) { [weak self] in self?.schedule(after: .seconds(1)) }
        NSFileCoordinator.addFilePresenter(presenter)
        self.presenter = presenter
    }

    /// Une préférence (ou, avec `secrets`, une connexion) a changé ici : elle est datée, puis envoyée.
    /// Hors synchronisation, rien n'est lu.
    func localValuesChanged(secrets: Bool = false) {
        guard isEnabled, !isApplying else { return }
        let now = clock()
        let current = localValues(secrets: secrets).mapValues(SyncedSettings.fingerprint)
        guard var observed else {
            observed = localValues(secrets: true).mapValues(SyncedSettings.fingerprint)
            return
        }
        var changed = false
        for (key, value) in current where (observed[key] ?? nil) != value {
            state.stamps[key] = now
            observed[key] = value
            changed = true
        }
        self.observed = observed
        if changed { saveState(); schedule(after: .seconds(2)) }
    }

    func schedule(after delay: Duration) {
        guard isEnabled else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            await self?.sync()
        }
    }

    // MARK: - KEF et Last.fm

    /// Ce Mac annonce un morceau de la KEF. Faux si un autre Mac l'a déjà fait dans les 2 dernières minutes.
    func claimKef(_ track: String) -> Bool {
        guard isEnabled else { return true }
        if KefOwnership.claimedByOther(track, claims: claims, machine: machine, now: clock()) { return false }
        ownClaim = KefClaim(track: track, at: clock())
        claims[machine] = ownClaim
        localValuesChanged(secrets: false)
        schedule(after: .milliseconds(300))
        return true
    }

    /// Seul le premier Mac à l'avoir annoncé envoie l'écoute.
    func ownsKef(_ track: String) -> Bool {
        guard isEnabled, let owner = KefOwnership.owner(of: track, claims: claims, now: clock()) else { return true }
        return owner == machine
    }

    /// Valeurs locales, déclaration KEF de ce Mac comprise.
    private func localValues(secrets: Bool) -> [String: Data?] {
        var values = synced?.values(secrets: secrets) ?? [:]
        values.updateValue(ownClaim.flatMap { try? JSONEncoder().encode($0) }, forKey: claimKey)
        return values
    }

    // MARK: - Activation

    /// Première activation sur ce Mac, ou nouvelle phrase après un changement ailleurs.
    func enable(passphrase: String) async {
        guard passphrase.count >= SyncCrypto.minimumPassphrase else {
            status = .needsPassphrase(String(localized: "Au moins \(SyncCrypto.minimumPassphrase) caractères."))
            return
        }
        guard folder.isAvailable else { status = .noICloud; return }
        isBusy = true
        defer { isBusy = false }
        let existing: Data?
        switch folder.read(Self.notesFile, presenter: presenter) {
        case .downloading:
            status = .needsPassphrase(String(localized: "Le fichier synchronisé est en cours de téléchargement par iCloud. Réessayez dans un instant."))
            return
        case .missing: existing = nil
        case .data(let data): existing = data
        }
        do throws(SyncError) {
            let (salt, iterations) = try existing.map(SyncCrypto.parameters) ?? (SyncCrypto.randomSalt(), self.iterations)
            let key = try await Self.derive(passphrase, salt: salt, iterations: iterations)
            if let existing { _ = try SyncCrypto.open(existing, with: key) }
            try keys.save(key)
        } catch {
            status = .needsPassphrase(error.message)
            return
        }
        // Les réglages et notes déjà présents ici sont fusionnés, jamais imposés.
        state = SyncState()
        saveState()
        isFirstSync = true
        isEnabled = true
        watch()
        await sync()
    }

    /// Nouveau sel et nouvelle clé ; les deux fichiers sont rechiffrés. Les autres Macs demanderont la nouvelle phrase.
    func changePassphrase(to passphrase: String) async -> String? {
        guard passphrase.count >= SyncCrypto.minimumPassphrase else { return String(localized: "Au moins \(SyncCrypto.minimumPassphrase) caractères.") }
        await sync()
        guard case .upToDate = status, let old = try? keys.load() else { return String(localized: "Synchronisez d’abord : \(statusText)") }
        isBusy = true
        defer { isBusy = false }
        do throws(SyncError) {
            let key = try await Self.derive(passphrase, salt: SyncCrypto.randomSalt(), iterations: iterations)
            for name in [Self.notesFile, Self.settingsFile] {
                guard case .data(let data) = folder.read(name, presenter: presenter) else { continue }
                try folder.write(try SyncCrypto.seal(try SyncCrypto.open(data, with: old), with: key), to: name, presenter: presenter)
            }
            try keys.save(key)
        } catch {
            return error.message
        }
        return nil
    }

    /// Les notes et réglages restent sur ce Mac ; le fichier iCloud n'est pas touché.
    func stop() {
        pending?.cancel()
        isEnabled = false
        try? keys.delete()
        state = SyncState()
        try? FileManager.default.removeItem(at: stateFile)
        claims = [:]
        ownClaim = nil
        observed = nil
        watch()
        status = .off
    }

    private nonisolated static func derive(_ passphrase: String, salt: Data, iterations: UInt32) async throws(SyncError) -> SyncKey {
        let result = await Task.detached(priority: .userInitiated) { () -> Result<SyncKey, SyncError> in
            do throws(SyncError) {
                return .success(SyncKey(key: try SyncCrypto.derive(passphrase: passphrase, salt: salt, iterations: iterations),
                                        salt: salt, iterations: iterations))
            } catch {
                return .failure(error)
            }
        }.value
        return try result.get()
    }

    // MARK: - Synchronisation

    func sync() async {
        guard isEnabled else { status = .off; return }
        guard folder.isAvailable else { status = .noICloud; return }
        let key: SyncKey
        do throws(SyncError) {
            guard let stored = try keys.load() else { status = .needsPassphrase(nil); return }
            key = stored
        } catch {
            status = .failed(error.message)
            return
        }
        status = .syncing
        let notesRead = folder.read(Self.notesFile, presenter: presenter)
        let settingsRead = folder.read(Self.settingsFile, presenter: presenter)
        guard notesRead != .downloading, settingsRead != .downloading else {
            // iCloud télécharge : rien n'est écrit, qui remplacerait la version distante.
            status = .waiting
            schedule(after: .seconds(15))
            return
        }
        do throws(SyncError) {
            let now = clock()
            // Notes : fichier, puis versions en conflit d'iCloud.
            var remoteNotes: [Note] = []
            var remoteTasks: [TaskItem] = []
            if case .data(let data) = notesRead {
                let document = try Self.notes(from: SyncCrypto.open(data, with: key))
                (remoteNotes, remoteTasks) = (document.records, document.tasks)
            }
            let notesConflicts = folder.conflicts(Self.notesFile)
            for version in notesConflicts {
                guard let data = folder.data(of: version) else { continue }
                let document = try Self.notes(from: SyncCrypto.open(data, with: key))
                remoteNotes = NotesMerge.merge(local: remoteNotes, remote: document.records, base: state.notesBase, now: now)
                remoteTasks = RecordMerge.merge(local: remoteTasks, remote: document.tasks, base: state.tasksBase, now: now)
            }
            var remoteSettings = SettingsDocument()
            if case .data(let data) = settingsRead { remoteSettings = try Self.settings(from: SyncCrypto.open(data, with: key)) }
            let settingsConflicts = folder.conflicts(Self.settingsFile)
            for version in settingsConflicts {
                guard let data = folder.data(of: version) else { continue }
                remoteSettings = Self.newest(remoteSettings, try Self.settings(from: SyncCrypto.open(data, with: key)))
            }

            // Notes locales illisibles : elles ne participent pas, le fichier synchronisé reste tel quel.
            let notesUsable = notes.isEditable
            var localNotes = notes.document.records
            if isFirstSync, !remoteNotes.isEmpty { localNotes.removeAll { $0.text.isEmpty && $0.deleted == nil } }
            let merged = notesUsable
                ? NotesMerge.merge(local: localNotes, remote: remoteNotes, base: state.notesBase, now: now)
                : remoteNotes
            let mergedTasks = notesUsable
                ? RecordMerge.merge(local: notes.tasks, remote: remoteTasks, base: state.tasksBase, now: now)
                : remoteTasks
            let activeID = notes.activeID
            let kept = notesUsable && notes.apply(merged, keepingActive: isEditing())
            if notesUsable { notes.applyTasks(mergedTasks) }

            let local = localValues(secrets: true)
            let (document, apply) = SyncedSettings.merge(local: local, base: state.settingsBase, stamps: state.stamps, remote: remoteSettings)
            isApplying = true
            synced?.apply(apply.filter { $0.key != claimKey })
            isApplying = false

            if notesUsable, notesRead == .missing || Self.sorted(merged) != Self.sorted(remoteNotes)
                || mergedTasks.sorted(by: { $0.id < $1.id }) != remoteTasks.sorted(by: { $0.id < $1.id }) || !notesConflicts.isEmpty {
                let payload = NotesDocument(notes: merged.filter { $0.deleted == nil }, tombstones: merged.filter { $0.deleted != nil },
                                            tasks: mergedTasks)
                try folder.write(try SyncCrypto.seal(Self.encode(payload), with: key), to: Self.notesFile, presenter: presenter)
            }
            folder.resolve(notesConflicts, of: Self.notesFile)
            if settingsRead == .missing || document != remoteSettings || !settingsConflicts.isEmpty {
                try folder.write(try SyncCrypto.seal(Self.encode(document), with: key), to: Self.settingsFile, presenter: presenter)
            }
            folder.resolve(settingsConflicts, of: Self.settingsFile)

            var base = notesUsable ? Dictionary(merged.map { ($0.id, $0.modified) }) { $1 } : state.notesBase
            // Texte en cours de saisie gardé : à la prochaine synchronisation, il sera comparé à la version distante.
            if kept { base[activeID] = state.notesBase[activeID] }
            state.notesBase = base
            if notesUsable { state.tasksBase = Dictionary(mergedTasks.map { ($0.id, $0.modified) }) { $1 } }
            for (key, mine) in local {
                state.settingsBase[key] = SyncedSettings.fingerprint(apply.keys.contains(key) ? apply[key] ?? nil : mine)
            }
            observed = localValues(secrets: true).mapValues(SyncedSettings.fingerprint)
            saveState()
            claims = document.entries.filter { $0.key.hasPrefix(SyncedSettings.claimPrefix) }.reduce(into: [:]) { result, entry in
                if let data = entry.value.value, let claim = try? JSONDecoder().decode(KefClaim.self, from: data) {
                    result[String(entry.key.dropFirst(SyncedSettings.claimPrefix.count))] = claim
                }
            }
            isFirstSync = false
            status = .upToDate(now)
        } catch .passphraseChanged {
            status = .needsPassphrase(SyncError.passphraseChanged.message)
        } catch {
            // Fichier illisible, d'une version future ou mauvaise clé : il reste tel quel.
            status = .failed(error.message)
        }
    }

    var statusText: String {
        switch status {
        case .off: String(localized: "Désactivée")
        case .noICloud: String(localized: "iCloud Drive n’est pas activé sur ce Mac.")
        case .needsPassphrase(let message): message ?? String(localized: "Phrase secrète requise sur ce Mac.")
        case .waiting: String(localized: "En attente d’iCloud : téléchargement en cours.")
        case .syncing: String(localized: "Synchronisation…")
        case .upToDate(let date):
            String(localized: "À jour, \(date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Format.locale)))")
        case .failed(let message): message
        }
    }

    // MARK: - Fichiers

    private static func encode<Value: Encodable>(_ value: Value) throws(SyncError) -> Data {
        guard let data = try? JSONEncoder().encode(value) else { throw .writeFailed }
        return data
    }

    private static func notes(from plain: Data) throws(SyncError) -> NotesDocument {
        guard let document = try? JSONDecoder().decode(NotesDocument.self, from: plain) else { throw .corrupt }
        return document
    }

    private static func settings(from plain: Data) throws(SyncError) -> SettingsDocument {
        guard let document = try? JSONDecoder().decode(SettingsDocument.self, from: plain) else { throw .corrupt }
        return document
    }

    private static func sorted(_ notes: [Note]) -> [Note] { notes.sorted { $0.id.uuidString < $1.id.uuidString } }

    /// Deux versions du fichier des réglages : la plus récente de chaque réglage.
    private static func newest(_ a: SettingsDocument, _ b: SettingsDocument) -> SettingsDocument {
        SettingsDocument(entries: a.entries.merging(b.entries) { $0.modified >= $1.modified ? $0 : $1 })
    }

    private func saveState() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        let manager = FileManager.default
        try? manager.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !manager.fileExists(atPath: stateFile.path) {
            manager.createFile(atPath: stateFile.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? data.write(to: stateFile)
    }
}
