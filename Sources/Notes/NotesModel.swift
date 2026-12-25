import AppKit
import Observation

/// Notes rapides, à la manière de Tot : une pastille de couleur par note, la première existe d'office.
@MainActor @Observable
final class NotesModel {
    static let paletteSize = 7
    static let saveDelay = Duration.milliseconds(500)

    private(set) var notes: [Note]
    private(set) var activeID: UUID
    private(set) var tombstones: [Note] = []
    /// Tâches de la liste Toolbar, enregistrées avec les notes.
    private(set) var tasks: [TaskItem] = []
    /// Tâches changées par la synchronisation.
    @ObservationIgnored var onTasksApplied: () -> Void = {}
    /// Lecture ou enregistrement impossible. En cas d'échec de lecture, rien n'est plus écrit.
    private(set) var failure: NotesError?
    /// Dernier « Copier tout », pour la confirmation.
    private(set) var copiedAll = false

    @ObservationIgnored private let vault: NotesVault?
    @ObservationIgnored private let saveDelay: Duration
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var copiedTask: Task<Void, Never>?
    /// Le fichier existant n'a pas pu être lu : il ne doit jamais être remplacé.
    @ObservationIgnored private var isLocked = false
    @ObservationIgnored private(set) var hasPendingSave = false
    /// Changement local, après l'enregistrement : la synchronisation suit.
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private let clock: () -> Date

    init(vault: NotesVault? = NotesVault(), saveDelay: Duration = NotesModel.saveDelay, clock: @escaping () -> Date = { .now }) {
        self.vault = vault
        self.saveDelay = saveDelay
        self.clock = clock
        var document: NotesDocument?
        do {
            document = try vault?.load()
        } catch {
            failure = error
            isLocked = true
        }
        let notes = document?.notes.isEmpty == false ? document!.notes : [Note(color: 0)]
        self.notes = notes
        tombstones = document?.tombstones ?? []
        tasks = document?.tasks ?? []
        activeID = notes.contains { $0.id == document?.activeID } ? document!.activeID! : notes[0].id
    }

    var activeIndex: Int { notes.firstIndex { $0.id == activeID } ?? 0 }
    var active: Note { notes[activeIndex] }
    var isEditable: Bool { !isLocked }

    func setText(_ text: String) {
        guard isEditable, notes[activeIndex].text != text else { return }
        notes[activeIndex].text = text
        notes[activeIndex].modified = clock()
        notes[activeIndex].isConflict = false
        scheduleSave()
    }

    @discardableResult
    func create() -> Note? {
        guard isEditable else { return nil }
        // Couleur pas encore prise si possible, sinon la suivante dans le cycle.
        let used = Set(notes.map(\.color))
        let next = (0..<Self.paletteSize).first { !used.contains($0) } ?? (notes.last.map { ($0.color + 1) % Self.paletteSize } ?? 0)
        let note = Note(color: next, order: (notes.map(\.order).max() ?? -1) + 1, modified: clock())
        notes.append(note)
        activeID = note.id
        scheduleSave()
        return note
    }

    /// ⌘1 à ⌘9 : index à partir de 0.
    func select(index: Int) {
        guard notes.indices.contains(index) else { return }
        select(notes[index].id)
    }

    func select(_ id: UUID) {
        guard notes.contains(where: { $0.id == id }), id != activeID else { return }
        activeID = id
        scheduleSave()
    }

    /// La dernière note n'est jamais supprimée : elle est vidée.
    func delete(_ id: UUID) {
        guard isEditable, let index = notes.firstIndex(where: { $0.id == id }) else { return }
        guard notes.count > 1 else { return clear(id) }
        var tombstone = notes.remove(at: index)
        tombstone.text = ""
        tombstone.deleted = clock()
        tombstone.modified = clock()
        tombstones.append(tombstone)
        if activeID == id { activeID = notes[min(index, notes.count - 1)].id }
        scheduleSave()
    }

    func clear(_ id: UUID) {
        guard isEditable, let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].text = ""
        notes[index].modified = clock()
        scheduleSave()
    }

    /// Copie marquée comme venant de Toolbar : elle n'entre pas dans l'historique du presse-papiers.
    func copyAll(to pasteboard: NSPasteboard) {
        Self.write(active.text, to: pasteboard)
        copiedAll = true
        copiedTask?.cancel()
        copiedTask = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            self?.copiedAll = false
        }
    }

    static func write(_ text: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, ClipboardStore.ownType], owner: nil)
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: ClipboardStore.ownType)
    }

    /// Texte de toutes les notes, pour l'export.
    var exportText: String {
        notes.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n———\n\n")
    }

    var document: NotesDocument { NotesDocument(notes: notes, activeID: activeID, tombstones: tombstones, tasks: tasks) }

    func updateTasks(_ change: (inout [TaskItem]) -> Void) {
        guard isEditable else { return }
        var updated = tasks
        change(&updated)
        guard updated != tasks else { return }
        tasks = updated
        scheduleSave()
    }

    /// Tâches fusionnées par la synchronisation.
    func applyTasks(_ records: [TaskItem]) {
        guard isEditable, records != tasks else { return }
        tasks = records
        hasPendingSave = true
        flush(notify: false)
        onTasksApplied()
    }

    /// Résultat d'une fusion. `keepingActive` : la note en cours de saisie garde son texte local.
    /// Renvoie `true` si le texte distant de cette note n'a pas été appliqué.
    @discardableResult
    func apply(_ records: [Note], keepingActive: Bool) -> Bool {
        guard isEditable else { return false }
        var records = records
        var kept = false
        if keepingActive, let local = notes.first(where: { $0.id == activeID }),
           let index = records.firstIndex(where: { $0.id == local.id }), records[index] != local {
            records[index] = local
            kept = true
        }
        let visible = records.filter { $0.deleted == nil }.sorted { ($0.order, $0.id.uuidString) < ($1.order, $1.id.uuidString) }
        let newTombstones = records.filter { $0.deleted != nil }
        guard visible != notes || newTombstones != tombstones else { return kept }
        notes = visible.isEmpty ? [Note(color: 0, modified: clock())] : visible
        tombstones = newTombstones
        if !notes.contains(where: { $0.id == activeID }) { activeID = notes[0].id }
        hasPendingSave = true
        flush(notify: false)
        return kept
    }

    /// Enregistre tout de suite ce qui attend : repli de la languette, fin de l'app.
    func flush() { flush(notify: true) }

    private func flush(notify: Bool) {
        guard hasPendingSave else { return }
        saveTask?.cancel()
        saveTask = nil
        save(notify: notify)
    }

    private func scheduleSave() {
        hasPendingSave = true
        saveTask?.cancel()
        let delay = saveDelay
        saveTask = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            self?.save()
        }
    }

    private func save(notify: Bool = true) {
        hasPendingSave = false
        guard !isLocked else { return }
        let limit = clock().addingTimeInterval(-NotesMerge.tombstoneLifetime)
        tombstones.removeAll { ($0.deleted ?? .distantFuture) < limit }
        tasks.removeAll { ($0.deleted ?? .distantFuture) < limit }
        if notify { onChange() }
        guard let vault else { return }
        do {
            try vault.save(document)
            failure = nil
        } catch {
            failure = error
            // Un fichier sans clé ne sera jamais remplacé, même plus tard dans la session.
            if error == .keyMissing { isLocked = true }
        }
    }
}
