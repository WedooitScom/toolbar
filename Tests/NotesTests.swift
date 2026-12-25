import AppKit
import CryptoKit
import Foundation
import Testing
@testable import ToolbarKit

/// Trousseau simulé : aucun essai ne lit ni n'écrit le vrai.
final class MemoryKeyStore: NotesKeyStore, @unchecked Sendable {
    var key: SymmetricKey?
    var loads = 0
    var failure: NotesError?
    func load() throws(NotesError) -> SymmetricKey? {
        loads += 1
        if let failure { throw failure }
        return key
    }
    func save(_ key: SymmetricKey) throws(NotesError) { self.key = key }
}

private func testFolder() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "toolbar-notes-tests-\(UUID().uuidString)/notes")
}

@MainActor
struct NotesVaultTests {
    let folder = testFolder()
    let keys = MemoryKeyStore()
    var vault: NotesVault { NotesVault(folder: folder, keys: keys) }

    func cleanUp() { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    @Test func encryptsAtRestWithPrivatePermissions() throws {
        defer { cleanUp() }
        let document = NotesDocument(notes: [Note(text: "identifiant fictif : demo / mot-de-passe-fictif", color: 0)], activeID: nil)
        try vault.save(document)
        let bytes = try Data(contentsOf: vault.file)
        #expect(bytes.range(of: Data("mot-de-passe-fictif".utf8)) == nil)
        #expect(try vault.load() == document)
        let file = try FileManager.default.attributesOfItem(atPath: vault.file.path)
        #expect((file[.posixPermissions] as? Int) == 0o600)
        let dir = try FileManager.default.attributesOfItem(atPath: folder.path)
        #expect((dir[.posixPermissions] as? Int) == 0o700)
        // Écriture atomique : aucun fichier temporaire ne reste.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["notes.sealed"])
        // Une autre clé ne lit pas le fichier.
        #expect(throws: NotesError.unreadable) { try NotesVault(folder: folder, keys: { let k = MemoryKeyStore(); k.key = SymmetricKey(size: .bits256); return k }()).load() }
    }

    @Test func noFileStartsEmptyWithoutReadingTheKeychain() throws {
        defer { cleanUp() }
        #expect(try vault.load() == nil)
        #expect(keys.loads == 0)
    }

    @Test func missingKeyNeverOverwritesTheFile() throws {
        defer { cleanUp() }
        try vault.save(NotesDocument(notes: [Note(text: "fictif", color: 0)]))
        let before = try Data(contentsOf: vault.file)
        keys.key = nil
        #expect(throws: NotesError.keyMissing) { try vault.load() }
        #expect(throws: NotesError.keyMissing) { try vault.save(NotesDocument(notes: [Note(text: "autre", color: 1)])) }
        #expect(keys.key == nil)
        #expect(try Data(contentsOf: vault.file) == before)

        let model = NotesModel(vault: vault, saveDelay: .zero)
        #expect(model.failure == .keyMissing)
        #expect(!model.isEditable)
        model.setText("perdu")
        model.create()
        model.flush()
        #expect(try Data(contentsOf: vault.file) == before)
    }

    @Test func corruptFileIsKept() throws {
        defer { cleanUp() }
        try vault.save(NotesDocument(notes: [Note(text: "fictif", color: 0)]))
        try Data("abîmé".utf8).write(to: vault.file)
        #expect(throws: NotesError.unreadable) { try vault.load() }
        let model = NotesModel(vault: vault, saveDelay: .zero)
        #expect(model.failure == .unreadable)
        model.setText("nouveau")
        model.flush()
        #expect(try Data(contentsOf: vault.file) == Data("abîmé".utf8))
    }

    @Test func keychainFailureKeepsNotesInMemory() throws {
        defer { cleanUp() }
        keys.failure = .keychain(-25308)
        let model = NotesModel(vault: vault, saveDelay: .zero)
        #expect(model.isEditable)
        model.setText("en mémoire")
        model.flush()
        #expect(model.failure == .keychain(-25308))
        #expect(model.active.text == "en mémoire")
        #expect(!FileManager.default.fileExists(atPath: vault.file.path))
    }

    @Test func savesAfterAShortDelayOrOnFlush() async throws {
        defer { cleanUp() }
        let model = NotesModel(vault: vault, saveDelay: .milliseconds(150))
        model.setText("a")
        model.setText("ab")
        #expect(!FileManager.default.fileExists(atPath: vault.file.path))
        try await Task.sleep(for: .milliseconds(400))
        #expect(try vault.load()?.notes.first?.text == "ab")
        model.setText("abc")
        #expect(model.hasPendingSave)
        model.flush()
        #expect(!model.hasPendingSave)
        #expect(try vault.load()?.notes.first?.text == "abc")
        // Relance : les notes et la note active reviennent.
        model.create()
        model.flush()
        let reopened = NotesModel(vault: vault)
        #expect(reopened.notes.map(\.text) == ["abc", ""])
        #expect(reopened.activeIndex == 1)
    }
}

@MainActor
struct NotesModelTests {
    @Test func firstNoteExistsAndColorsCycle() {
        let model = NotesModel(vault: nil)
        #expect(model.notes.count == 1)
        for _ in 0..<8 { model.create() }
        let colors = model.notes.map(\.color)
        #expect(Array(colors.prefix(7)) == Array(0..<7))
        #expect(colors[7] == 0)
        #expect(Set(model.notes.map(\.id)).count == 9)
        #expect(model.activeIndex == 8)
    }

    @Test func selectDeleteAndClear() {
        let model = NotesModel(vault: nil)
        model.setText("un")
        let second = model.create()!
        model.setText("deux")
        model.create()
        model.select(index: 1)
        #expect(model.active.id == second.id)
        model.select(index: 12)
        #expect(model.active.id == second.id)
        model.delete(second.id)
        #expect(model.notes.count == 2)
        #expect(model.activeIndex == 1)
        model.clear(model.notes[0].id)
        #expect(model.notes[0].text.isEmpty)
        model.delete(model.notes[0].id)
        model.setText("dernière")
        // La dernière note n'est jamais supprimée : elle est vidée.
        model.delete(model.active.id)
        #expect(model.notes.count == 1)
        #expect(model.active.text.isEmpty)
    }

    @Test func copiesAreExcludedFromTheClipboardHistory() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.nicolasdeloyer.toolbar.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardStore(defaults: MemoryDefaults(), storage: nil)
        let model = NotesModel(vault: nil)
        model.setText("secret fictif")
        model.copyAll(to: pasteboard)
        #expect(pasteboard.string(forType: .string) == "secret fictif")
        #expect(model.copiedAll)
        history.capture(from: pasteboard, frontApp: ("com.exemple.editeur", "Éditeur"))
        #expect(history.items.isEmpty)

        // ⌘C dans l'éditeur.
        let text = NoteTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        text.string = "autre secret fictif"
        text.selectAll(nil)
        pasteboard.clearContents()
        #expect(text.writeSelection(to: pasteboard, types: text.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string) == "autre secret fictif")
        #expect(pasteboard.types?.contains(ClipboardStore.ownType) == true)
        history.capture(from: pasteboard, frontApp: ("com.exemple.editeur", "Éditeur"))
        #expect(history.items.isEmpty)
    }
}

@MainActor
struct NoteEditorTests {
    private func event(_ characters: String, modifiers: NSEvent.ModifierFlags = .command, keyCode: UInt16 = 0, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber,
                                      context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }

    @Test func plainTextWithoutSubstitutions() {
        let text = NoteTextView(frame: .zero)
        #expect(!text.isRichText)
        #expect(text.allowsUndo)
        #expect(!text.isAutomaticQuoteSubstitutionEnabled)
        #expect(!text.isAutomaticDashSubstitutionEnabled)
        #expect(!text.isAutomaticTextReplacementEnabled)
        #expect(!text.isAutomaticSpellingCorrectionEnabled)
        #expect(!text.isContinuousSpellCheckingEnabled)
        #expect(!text.isAutomaticLinkDetectionEnabled)
        #expect(text.readablePasteboardTypes == [.string])
    }

    @Test func shortcutsInTheEditor() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [], backing: .buffered, defer: true)
        let text = NoteTextView(frame: window.contentLayoutRect)
        window.contentView = text
        var created = 0
        var selected: [Int] = []
        var escaped = 0
        text.onNew = { created += 1 }
        text.onSelect = { selected.append($0) }
        text.onEscape = { escaped += 1 }
        // Sans le clavier, aucun raccourci n'est pris.
        #expect(!text.performKeyEquivalent(with: try event("n", in: window)))
        window.makeFirstResponder(text)
        #expect(text.performKeyEquivalent(with: try event("n", in: window)))
        #expect(text.performKeyEquivalent(with: try event("3", in: window)))
        #expect(text.performKeyEquivalent(with: try event("9", in: window)))
        #expect(!text.performKeyEquivalent(with: try event("0", in: window)))
        #expect(!text.performKeyEquivalent(with: try event("n", modifiers: [.command, .option], in: window)))
        text.cancelOperation(nil)
        #expect(created == 1)
        #expect(selected == [2, 8])
        #expect(escaped == 1)
        // Annuler, rétablir.
        text.insertText("abc", replacementRange: NSRange(location: 0, length: 0))
        text.breakUndoCoalescing()
        #expect(text.performKeyEquivalent(with: try event("z", in: window)))
        #expect(text.string.isEmpty)
        #expect(text.performKeyEquivalent(with: try event("z", modifiers: [.command, .shift], in: window)))
        #expect(text.string == "abc")
    }

    @Test func panelTakesTheKeyboardOnlyWhileEditingANote() throws {
        let tab = TabModel()
        let controller = TabController(model: tab, music: MusicModel(favorites: RadioFavorites(defaults: MemoryDefaults()), speaker: SpeakerModel { KefClient(host: "enceinte.test", send: FakeSpeaker.send()) },
                                                                      player: FakePlayer(), lastfm: LastFMTests.model(credentials: nil), defaults: MemoryDefaults()),
                                       notes: NotesModel(vault: nil), actions: PanelActions())
        let panel = controller.canvasWindow
        defer {
            tab.collapse()
            panel.orderOut(nil)
        }
        tab.expand(withPointer: false)
        tab.open(.clipboard)
        // Les autres volets ne prennent jamais le clavier.
        tab.beginEditing()
        #expect(!tab.isEditing)
        #expect(!panel.canBecomeKey)
        tab.open(.notes)
        tab.beginEditing()
        #expect(tab.isEditing)
        #expect(panel.canBecomeKey)
        #expect(panel.isKeyWindow)
        // Pendant la saisie, la languette ne se replie pas quand le pointeur s'éloigne.
        #expect(!tab.pointerMoved(to: CGPoint(x: 1, y: 1), in: CGSize(width: 354, height: 900)))
        #expect(tab.isExpanded)
        // Échap.
        tab.endEditing()
        #expect(!panel.isKeyWindow)
        #expect(!panel.canBecomeKey)
        // Changer de volet ou replier arrête aussi la saisie.
        tab.beginEditing()
        tab.open(.weather)
        #expect(!tab.isEditing)
        #expect(!panel.isKeyWindow)
        tab.open(.notes)
        tab.beginEditing()
        tab.collapse()
        #expect(!tab.isEditing)
        #expect(!panel.isKeyWindow)
        // Volet Tâches : clavier le temps de la saisie, rendu à Échap ou au changement de volet.
        tab.expand(withPointer: false)
        tab.open(.tasks)
        tab.beginEditing()
        #expect(tab.isEditing && panel.isKeyWindow)
        tab.open(.notes)
        #expect(!tab.isEditing && !panel.isKeyWindow)
        tab.open(.tasks)
        tab.beginEditing()
        tab.endEditing()
        #expect(!panel.isKeyWindow && !panel.canBecomeKey)
    }
}
