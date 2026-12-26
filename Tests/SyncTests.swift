import CryptoKit
import Foundation
import Testing
@testable import ToolbarKit

private func hex(_ key: SymmetricKey) -> String { key.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() } }

final class MemorySyncKeyStore: SyncKeyStore, @unchecked Sendable {
    var key: SyncKey?
    func load() throws(SyncError) -> SyncKey? { key }
    func save(_ key: SyncKey) throws(SyncError) { self.key = key }
    func delete() throws(SyncError) { key = nil }
}

final class SyncGoogleStore: CredentialStore, @unchecked Sendable {
    var value: GoogleCredentials?
    func load() -> GoogleCredentials? { value }
    func save(_ credentials: GoogleCredentials) { value = credentials }
}

final class SyncLastFMStore: LastFMStore, @unchecked Sendable {
    var value: LastFMCredentials?
    func load() throws(LastFMError) -> LastFMCredentials? { value }
    func save(_ credentials: LastFMCredentials?) throws(LastFMError) { value = credentials }
}

@Suite struct SyncCryptoTests {
    /// Vecteurs publiés de PBKDF2-HMAC-SHA256 (« password » / « salt », 32 octets).
    @Test func derivationMatchesKnownVectors() throws {
        let salt = Data("salt".utf8)
        #expect(hex(try SyncCrypto.derive(passphrase: "password", salt: salt, iterations: 1))
            == "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b")
        #expect(hex(try SyncCrypto.derive(passphrase: "password", salt: salt, iterations: 4096))
            == "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a")
        #expect(SyncCrypto.iterations >= 600_000)
        #expect(SyncCrypto.randomSalt().count == 16 && SyncCrypto.randomSalt() != SyncCrypto.randomSalt())
    }

    private func key(_ phrase: String, salt: Data = Data(repeating: 7, count: 16)) throws -> SyncKey {
        SyncKey(key: try SyncCrypto.derive(passphrase: phrase, salt: salt, iterations: 1000), salt: salt, iterations: 1000)
    }

    @Test func sealsWithAuthenticatedHeader() throws {
        let good = try key("phrase secrète de test")
        let sealed = try SyncCrypto.seal(Data("texte fictif".utf8), with: good)
        #expect(sealed.prefix(4) == Data("TBSY".utf8) && sealed[4] == 1)
        #expect(sealed.range(of: Data("texte fictif".utf8)) == nil)
        #expect(try SyncCrypto.open(sealed, with: good) == Data("texte fictif".utf8))
        #expect(throws: SyncError.wrongPassphrase) { try SyncCrypto.open(sealed, with: try key("mauvaise phrase de test")) }
        #expect(throws: SyncError.passphraseChanged) { try SyncCrypto.open(sealed, with: try key("phrase secrète de test", salt: Data(repeating: 9, count: 16))) }
        var future = sealed
        future[4] = 2
        #expect(throws: SyncError.futureVersion) { try SyncCrypto.open(future, with: good) }
        var tampered = sealed
        tampered[tampered.count - 1] ^= 1
        #expect(throws: SyncError.wrongPassphrase) { try SyncCrypto.open(tampered, with: good) }
        #expect(throws: SyncError.corrupt) { try SyncCrypto.open(Data("pas un fichier".utf8), with: good) }
    }
}

@Suite struct NotesMergeTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let id = UUID()

    @Test func newNotesFromBothSidesAreKept() {
        let a = Note(text: "A", color: 0, modified: t0), b = Note(text: "B", color: 1, order: 1, modified: t0)
        #expect(NotesMerge.merge(local: [a], remote: [b], base: [:], now: t0).map(\.text) == ["A", "B"])
    }

    @Test func oneSidedChangeWinsWhateverTheClocks() {
        // Le Mac distant retarde d'une heure : sa modification reste la seule, elle gagne.
        let synced = Note(id: id, text: "v1", color: 0, modified: t0)
        let remote = Note(id: id, text: "v2 distant", color: 0, modified: t0.addingTimeInterval(-3600))
        #expect(NotesMerge.merge(local: [synced], remote: [remote], base: [id: t0], now: t0).map(\.text) == ["v2 distant"])
        let local = Note(id: id, text: "v2 local", color: 0, modified: t0.addingTimeInterval(-7200))
        #expect(NotesMerge.merge(local: [local], remote: [synced], base: [id: t0], now: t0).map(\.text) == ["v2 local"])
    }

    @Test func deletionPropagatesAndExpires() {
        let note = Note(id: id, text: "v1", color: 0, modified: t0)
        let tombstone = Note(id: id, color: 0, modified: t0.addingTimeInterval(10), deleted: t0.addingTimeInterval(10))
        let merged = NotesMerge.merge(local: [note], remote: [tombstone], base: [id: t0], now: t0)
        #expect(merged.count == 1 && merged[0].deleted != nil)
        #expect(NotesMerge.merge(local: [tombstone], remote: [], base: [:], now: t0.addingTimeInterval(31 * 86_400)).isEmpty)
        // Absente du fichier et inchangée ici depuis la synchro : retirée.
        #expect(NotesMerge.merge(local: [note], remote: [], base: [id: t0], now: t0).isEmpty)
    }

    @Test func twoSidedEditKeepsBothTexts() {
        let local = Note(id: id, text: "texte local", color: 0, modified: t0.addingTimeInterval(20))
        let remote = Note(id: id, text: "texte distant", color: 0, modified: t0.addingTimeInterval(30))
        let merged = NotesMerge.merge(local: [local], remote: [remote], base: [id: t0], now: t0)
        #expect(Set(merged.map(\.text)) == ["texte local", "texte distant"])
        #expect(merged.first { $0.id == id }?.text == "texte distant")
        #expect(merged.first { $0.id != id }?.isConflict == true)
        // Les deux Macs créent la même copie : pas de doublon à la fusion suivante.
        let other = NotesMerge.merge(local: [remote], remote: [local], base: [id: t0], now: t0)
        #expect(Set(other.map(\.id)) == Set(merged.map(\.id)))
    }

    @Test func textBeatsConcurrentDeletion() {
        let edited = Note(id: id, text: "ajouté", color: 0, modified: t0.addingTimeInterval(5))
        let deleted = Note(id: id, color: 0, modified: t0.addingTimeInterval(50), deleted: t0.addingTimeInterval(50))
        #expect(NotesMerge.merge(local: [edited], remote: [deleted], base: [id: t0], now: t0).map(\.text) == ["ajouté"])
    }
}

@MainActor @Suite struct SyncedSettingsTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func lastChangeWinsPerSetting() {
        let one = SyncedSettings.encode(1), two = SyncedSettings.encode(2), three = SyncedSettings.encode(3)
        let base = ["a": SyncedSettings.fingerprint(one), "b": SyncedSettings.fingerprint(one), "c": SyncedSettings.fingerprint(one)]
        let remote = SettingsDocument(entries: [
            "a": SettingEntry(value: one, modified: t0),
            "b": SettingEntry(value: two, modified: t0),
            "c": SettingEntry(value: three, modified: t0.addingTimeInterval(10)),
        ])
        let (document, apply) = SyncedSettings.merge(local: ["a": two, "b": one, "c": two], base: base,
                                                     stamps: ["a": t0.addingTimeInterval(5), "c": t0.addingTimeInterval(5)], remote: remote)
        #expect(document.entries["a"]?.value == two)
        #expect(apply["b"] == .some(two))
        #expect(apply["c"] == .some(three) && document.entries["c"]?.value == three)
    }

    /// Mac neuf : ses valeurs par défaut ne remplacent pas celles des autres.
    @Test func freshMacAdoptsRemoteValues() {
        let remote = SettingsDocument(entries: ["a": SettingEntry(value: SyncedSettings.encode(70), modified: t0)])
        let (document, apply) = SyncedSettings.merge(local: ["a": SyncedSettings.encode(30), "b": SyncedSettings.encode(true)],
                                                     base: [:], stamps: [:], remote: remote)
        #expect(apply["a"] == .some(SyncedSettings.encode(70)))
        #expect(document.entries["b"] != nil)
    }

    @Test func machineSettingsStayLocal() {
        let keys = Set(SyncedSettings.defaultsKeys)
        for local in ["musicOutput", "musicExclusive", "macVolume", "kefHost", MusicModel.speakerSeenKey, "isTabVisible", ClipboardStore.persistKey,
                      ClipboardStore.pausedKey, ShelfStore.removesAfterDropKey, "reminder.done", EdgeBarModel.dismissedKey, "claudePath", SyncEngine.enabledKey, AppLanguage.key] {
            #expect(!keys.contains(local), "\(local)")
        }
        #expect(keys.isSuperset(of: [RadioFavorites.key, GlassAppearance.tintKey, GlassAppearance.transparencyKey, AppModel.weatherPlaceKey,
                                     LimitAlerts.thresholdKey, LimitAlerts.Kind.codexSession.enabledKey, LimitAlerts.Kind.codexWeek.enabledKey,
                                     ReminderPlan.leadKey, ClipboardStore.excludedKey, MusicModel.badgeKey, "bar.glow"] + BarSettings.keys))
    }

    @Test func firstKefClaimOwnsTheScrobble() {
        let claims = ["A": KefClaim(track: "x|y", at: t0), "B": KefClaim(track: "x|y", at: t0.addingTimeInterval(3))]
        #expect(KefOwnership.owner(of: "x|y", claims: claims, now: t0.addingTimeInterval(200)) == "A")
        #expect(KefOwnership.claimedByOther("x|y", claims: claims, machine: "B", now: t0.addingTimeInterval(60)))
        #expect(!KefOwnership.claimedByOther("x|y", claims: claims, machine: "B", now: t0.addingTimeInterval(200)))
        #expect(KefOwnership.owner(of: "autre", claims: claims, now: t0) == nil)
    }
}

/// Deux « Macs » qui partagent un dossier temporaire à la place d'iCloud Drive. Aucun vrai Trousseau.
@MainActor @Suite struct SyncEngineTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "toolbar-sync-\(UUID().uuidString)")
    var folder: CloudFolder { CloudFolder(url: root.appending(path: "CloudDocs/Toolbar")) }
    let phrase = "phrase de test fictive"

    @MainActor final class Mac {
        let defaults = MemoryDefaults()
        let keys = MemorySyncKeyStore()
        let google = SyncGoogleStore()
        let lastfm = SyncLastFMStore()
        let notes = NotesModel(vault: nil)
        let values: AppSyncedValues
        let engine: SyncEngine
        var applied: Set<String> = []

        @MainActor init(_ folder: CloudFolder, state: URL) {
            values = AppSyncedValues(defaults: defaults, google: google, lastfm: lastfm)
            engine = SyncEngine(folder: folder, keys: keys, notes: notes, synced: values, defaults: defaults, stateFile: state, iterations: 1000)
            values.onApplied = { [unowned self] in self.applied.formUnion($0) }
        }
    }

    private func mac(_ name: String) throws -> Mac {
        try FileManager.default.createDirectory(at: root.appending(path: "CloudDocs"), withIntermediateDirectories: true)
        return Mac(folder, state: root.appending(path: "\(name)-state.json"))
    }

    private func bytes(_ name: String) -> Data? { try? Data(contentsOf: folder.file(name)) }

    @Test func secondMacReceivesNotesSettingsAndAccounts() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try mac("a"), b = try mac("b")
        a.notes.setText("note fictive A")
        a.defaults.set(55, forKey: LimitAlerts.thresholdKey)
        a.defaults.set("mac", forKey: "musicOutput")
        a.google.value = GoogleCredentials(clientID: "id-fictif", clientSecret: "secret-fictif", refreshToken: "jeton-fictif")
        a.lastfm.value = LastFMCredentials(key: "cle-fictive", secret: "secret-fictif", session: "session-fictive", user: "test")
        await a.engine.enable(passphrase: phrase)
        #expect(a.engine.status.isUpToDate)
        let sealed = try #require(bytes(SyncEngine.notesFile))
        #expect(sealed.range(of: Data("note fictive A".utf8)) == nil)
        #expect(bytes(SyncEngine.settingsFile)?.range(of: Data("jeton-fictif".utf8)) == nil)

        b.notes.setText("note fictive B")
        b.defaults.set("kef", forKey: "musicOutput")
        await b.engine.enable(passphrase: phrase)
        #expect(b.engine.status.isUpToDate)
        #expect(Set(b.notes.notes.map(\.text)) == ["note fictive A", "note fictive B"])
        #expect(b.defaults.object(forKey: LimitAlerts.thresholdKey) as? Int == 55)
        #expect(b.defaults.string(forKey: "musicOutput") == "kef")
        #expect(b.google.value?.refreshToken == "jeton-fictif")
        #expect(b.lastfm.value?.session == "session-fictive")
        #expect(b.applied.isSuperset(of: [SyncedSettings.googleKey, SyncedSettings.lastfmKey, LimitAlerts.thresholdKey]))

        // Retour vers A, puis déconnexion Last.fm sur B : A est déconnecté aussi.
        await a.engine.sync()
        #expect(Set(a.notes.notes.map(\.text)) == ["note fictive A", "note fictive B"])
        b.lastfm.value?.session = nil
        b.engine.localValuesChanged(secrets: true)
        await b.engine.sync()
        await a.engine.sync()
        #expect(a.lastfm.value?.session == nil && a.lastfm.value?.key == "cle-fictive")
    }

    @Test func wrongPassphraseAndUnreadableFilesAreNeverOverwritten() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try mac("a"), b = try mac("b")
        a.notes.setText("note fictive")
        await a.engine.enable(passphrase: phrase)
        let before = try #require(bytes(SyncEngine.notesFile))
        await b.engine.enable(passphrase: "autre phrase fictive")
        #expect(!b.engine.isEnabled && b.engine.statusText == SyncError.wrongPassphrase.message)
        #expect(bytes(SyncEngine.notesFile) == before)

        var future = before
        future[4] = 9
        try future.write(to: folder.file(SyncEngine.notesFile))
        a.notes.setText("modifiée")
        await a.engine.sync()
        #expect(a.engine.statusText == SyncError.futureVersion.message)
        #expect(bytes(SyncEngine.notesFile) == future)

        try Data("abîmé".utf8).write(to: folder.file(SyncEngine.notesFile))
        await a.engine.sync()
        #expect(a.engine.statusText == SyncError.corrupt.message)
        #expect(bytes(SyncEngine.notesFile) == Data("abîmé".utf8))
    }

    @Test func missingICloudAndPendingDownload() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let lonely = Mac(CloudFolder(url: root.appending(path: "absent/Toolbar")), state: root.appending(path: "s.json"))
        await lonely.engine.enable(passphrase: phrase)
        #expect(lonely.engine.status == .noICloud && !lonely.engine.isICloudAvailable)

        let a = try mac("a")
        await a.engine.enable(passphrase: phrase)
        let written = bytes(SyncEngine.notesFile)
        // Fichier présent dans iCloud mais pas encore sur ce Mac.
        try FileManager.default.removeItem(at: folder.file(SyncEngine.notesFile))
        try Data().write(to: folder.url.appending(path: ".\(SyncEngine.notesFile).icloud"))
        a.notes.setText("en attente")
        await a.engine.sync()
        #expect(a.engine.status == .waiting)
        #expect(bytes(SyncEngine.notesFile) == nil && written != nil)
    }

    @Test func editingKeepsLocalTextThenMakesConflictCopy() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try mac("a"), b = try mac("b")
        a.notes.setText("v1")
        await a.engine.enable(passphrase: phrase)
        await b.engine.enable(passphrase: phrase)
        a.notes.setText("v2 écrite sur A")
        await a.engine.sync()
        #expect(b.notes.notes.count == 1)
        var editing = true
        b.engine.isEditing = { editing }
        b.notes.setText("v2 en cours sur B")
        await b.engine.sync()
        #expect(b.notes.active.text == "v2 en cours sur B")
        editing = false
        await b.engine.sync()
        #expect(Set(b.notes.notes.map(\.text)) == ["v2 écrite sur A", "v2 en cours sur B"])
        #expect(b.notes.notes.contains { $0.isConflict })
    }

    @Test func changeAndStop() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try mac("a"), b = try mac("b")
        a.notes.setText("note fictive")
        await a.engine.enable(passphrase: phrase)
        await b.engine.enable(passphrase: phrase)
        #expect(await a.engine.changePassphrase(to: "nouvelle phrase fictive") == nil)
        await b.engine.sync()
        #expect(b.engine.needsPassphrase && b.engine.statusText == SyncError.passphraseChanged.message)
        await b.engine.enable(passphrase: "nouvelle phrase fictive")
        #expect(b.engine.status.isUpToDate)

        let file = bytes(SyncEngine.notesFile)
        b.engine.stop()
        #expect(!b.engine.isEnabled && b.keys.key == nil)
        #expect(bytes(SyncEngine.notesFile) == file)
        #expect(b.notes.notes.map(\.text) == ["note fictive"])
    }
}

extension SyncEngine.Status {
    var isUpToDate: Bool { if case .upToDate = self { true } else { false } }
}
