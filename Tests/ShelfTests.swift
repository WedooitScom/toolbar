import AppKit
import Foundation
import Testing
@testable import ToolbarKit

/// Dossier temporaire propre à chaque test : l'étagère n'y voit que des fichiers fictifs.
struct ShelfFolder {
    let root = FileManager.default.temporaryDirectory.appending(path: "toolbar-shelf-\(UUID().uuidString)")

    init() { try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }

    @discardableResult
    func file(_ name: String, bytes: Int = 10) -> URL {
        let url = root.appending(path: name)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: Data(repeating: 7, count: bytes))
        return url
    }

    func folder(_ name: String) -> URL {
        let url = root.appending(path: name, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    var storage: ShelfStorage { ShelfStorage(file: root.appending(path: "support/shelf.json")) }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

/// Presse-papiers de glisser simulé : un presse-papiers nommé, jamais le vrai.
final class FakeDraggingInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingSourceOperationMask: NSDragOperation

    @MainActor init(urls: [URL], mask: NSDragOperation = [.copy, .link, .generic, .move]) {
        draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("com.nicolasdeloyer.toolbar.tests.drag.\(UUID().uuidString)"))
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(urls as [NSURL])
        draggingSourceOperationMask = mask
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}

    @MainActor func discard() { draggingPasteboard.releaseGlobally() }
}

@MainActor
struct ShelfTests {
    let folder = ShelfFolder()
    let defaults = MemoryDefaults()

    func store(persisted: Bool = false) -> ShelfStore { ShelfStore(defaults: defaults, storage: persisted ? folder.storage : nil) }

    @Test func addsNewestFirstInDropOrder() {
        defer { folder.remove() }
        let store = store()
        let (a, b, c) = (folder.file("a.txt"), folder.file("b.txt"), folder.file("c.txt"))
        #expect(store.add([a]) == 1)
        #expect(store.add([b, c]) == 2)
        #expect(store.items.map(\.name) == ["b.txt", "c.txt", "a.txt"])
    }

    @Test func duplicateMovesUpInsteadOfDoubling() {
        defer { folder.remove() }
        let store = store()
        let (a, b) = (folder.file("a.txt"), folder.file("b.txt"))
        store.add([a, b, a])
        #expect(store.items.map(\.name) == ["a.txt", "b.txt"])
        let id = store.items[1].id
        // Même fichier par un autre chemin : une seule entrée, qui garde son identifiant.
        store.add([folder.root.appending(path: "sous/../b.txt")])
        #expect(store.items.map(\.name) == ["b.txt", "a.txt"])
        #expect(store.items[0].id == id)
    }

    @Test func ignoresMissingFilesAndWebAddresses() {
        defer { folder.remove() }
        let store = store()
        #expect(store.add([folder.root.appending(path: "absent.txt"), URL(string: "https://example.com/a.txt")!]) == 0)
        #expect(store.items.isEmpty)
    }

    @Test func removingNeverDeletesTheFile() {
        defer { folder.remove() }
        let store = store()
        let (a, b) = (folder.file("a.txt"), folder.file("b.txt"))
        store.add([a, b])
        store.remove(store.items[0].id)
        #expect(store.items.map(\.name) == ["b.txt"])
        store.removeAll()
        #expect(store.items.isEmpty)
        #expect(FileManager.default.fileExists(atPath: a.path))
        #expect(FileManager.default.fileExists(atPath: b.path))
    }

    @Test func persistsInItsOwnFile() throws {
        defer { folder.remove() }
        let first = store(persisted: true)
        let (a, b) = (folder.file("a.txt"), folder.folder("Dossier fictif"))
        first.add([a, b])
        let file = folder.storage.file
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
        // Une référence, pas une copie : le fichier enregistré ne contient que des chemins.
        #expect(try Data(contentsOf: file).count < 1000)
        let second = store(persisted: true)
        #expect(second.items == first.items)
        #expect(second.status(of: second.items[0].id) == .file(size: 10))
        second.removeAll()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(store(persisted: true).items.isEmpty)
    }

    @Test func movedOrDeletedFileShowsAsMissing() throws {
        defer { folder.remove() }
        let (a, b) = (folder.file("a.txt"), folder.file("b.txt"))
        let first = store(persisted: true)
        first.add([a, b])
        try FileManager.default.removeItem(at: a)
        try FileManager.default.moveItem(at: b, to: folder.root.appending(path: "b déplacé.txt"))
        let store = store(persisted: true)
        #expect(store.items.count == 2)
        #expect(store.items.allSatisfy { store.status(of: $0.id) == .missing })
        #expect(store.draggableURLs(for: Set(store.items.map(\.id))).isEmpty)
        // Remis à sa place, il revient à la vérification suivante.
        folder.file("a.txt", bytes: 3)
        store.refresh()
        #expect(store.status(of: store.items[0].id) == .file(size: 3))
    }

    @Test func statusGivesSizeOrFolder() {
        defer { folder.remove() }
        let store = store()
        store.add([folder.file("gros.bin", bytes: 4096), folder.folder("Dossier")])
        #expect(store.status(of: store.items[0].id) == .file(size: 4096))
        guard case .folder = store.status(of: store.items[1].id) else { Issue.record("dossier attendu"); return }
    }

    @Test func dragKeepsListOrder() {
        defer { folder.remove() }
        let store = store()
        store.add([folder.file("a.txt"), folder.file("b.txt"), folder.file("c.txt")])
        let ids = Set([store.items[2].id, store.items[0].id])
        #expect(store.draggableURLs(for: ids).map(\.url.lastPathComponent) == ["a.txt", "c.txt"])
    }

    @Test func removeAfterDropIsOffByDefault() {
        defer { folder.remove() }
        let store = store()
        store.add([folder.file("a.txt"), folder.file("b.txt")])
        #expect(!store.removesAfterDrop)
        store.dropped([store.items[0].id], operation: .copy)
        #expect(store.items.count == 2)
        store.removesAfterDrop = true
        #expect(defaults.object(forKey: ShelfStore.removesAfterDropKey) as? Bool == true)
        // Dépôt refusé ou annulé : rien n'est retiré.
        store.dropped([store.items[0].id], operation: [])
        #expect(store.items.count == 2)
        store.dropped([store.items[0].id], operation: .copy)
        #expect(store.items.map(\.name) == ["b.txt"])
        #expect(ShelfStore(defaults: defaults, storage: nil).removesAfterDrop)
    }

    /// Le réglage et l'étagère restent sur ce Mac.
    @Test func shelfIsNotSynced() {
        #expect(!SyncedSettings.defaultsKeys.contains(ShelfStore.removesAfterDropKey))
        #expect(ShelfStorage.standard?.file.path.contains("Mobile Documents") == false)
    }

    @Test func dragOutNeverMovesTheFile() {
        let mask = ShelfDragView.operationMask(for: .outsideApplication)
        #expect(mask.contains(.copy) && !mask.contains(.move) && !mask.contains(.delete))
        // Glisser vers Toolbar elle-même : refusé, l'élément est déjà sur l'étagère.
        #expect(ShelfDragView.operationMask(for: .withinApplication).isEmpty)
        #expect(ShelfDrop.operation(for: [.move, .copy, .link]) == .copy)
        #expect(ShelfDrop.operation(for: [.link, .generic]) == .link)
        #expect(ShelfDrop.operation(for: .move).isEmpty)
    }

    @Test func readsFileURLsFromDragPasteboard() {
        defer { folder.remove() }
        let urls = [folder.file("a.txt"), folder.folder("Dossier")]
        let info = FakeDraggingInfo(urls: urls)
        defer { info.discard() }
        #expect(ShelfDrop.hasFiles(info.draggingPasteboard))
        #expect(ShelfDrop.urls(from: info.draggingPasteboard).map(\.standardizedFileURL.path) == urls.map(\.standardizedFileURL.path))
        let text = NSPasteboard(name: NSPasteboard.Name("com.nicolasdeloyer.toolbar.tests.drag.\(UUID().uuidString)"))
        defer { text.releaseGlobally() }
        text.clearContents()
        text.setString("texte fictif", forType: .string)
        #expect(!ShelfDrop.hasFiles(text))
    }

    @Test func dropZoneAcceptsFilesOnly() {
        defer { folder.remove() }
        var entered = 0, dropped: [URL] = []
        let zone = DropZoneView()
        zone.onEnter = { entered += 1 }
        zone.onDrop = { dropped = $0 }
        let files = FakeDraggingInfo(urls: [folder.file("a.txt")])
        defer { files.discard() }
        #expect(zone.draggingEntered(files) == .copy)
        #expect(entered == 1)
        #expect(zone.performDragOperation(files))
        #expect(dropped.map(\.lastPathComponent) == ["a.txt"])
        let web = FakeDraggingInfo(urls: [URL(string: "https://example.com")!])
        defer { web.discard() }
        #expect(zone.draggingEntered(web).isEmpty)
        #expect(entered == 1)
    }

    /// Glisser entrant : déploiement immédiat sur l'Étagère, sans repli ni changement de volet jusqu'à la fin.
    @Test func incomingDragOpensShelfAndHoldsIt() async throws {
        let model = TabModel(delays: .init(collapse: .milliseconds(20), collapseAfterPeriodChange: .milliseconds(20),
                                           open: .milliseconds(5), openAfterExpanding: .milliseconds(5)))
        let size = CGSize(width: 354, height: 1000)
        model.receiveDrag()
        #expect(model.isExpanded && model.openItem == .shelf)
        #expect(model.isDragging)
        let notes = model.layout.cellFrame(TabItem.allCases.firstIndex(of: .notes)!, in: size)
        model.pointerMoved(to: CGPoint(x: notes.midX, y: notes.midY), in: size)
        model.pointerMoved(to: CGPoint(x: 5, y: 5), in: size)
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.isExpanded && model.openItem == .shelf)
        var ended = false
        model.onDragEnd = { ended = true }
        model.endDrag()
        #expect(ended && !model.isDragging)
        model.pointerMoved(to: CGPoint(x: 5, y: 5), in: size)
        for _ in 0..<100 where model.isExpanded { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!model.isExpanded)
    }

    @Test func shelfSitsNextToClipboard() {
        let items = TabItem.allCases
        #expect(items.firstIndex(of: .shelf) == items.firstIndex(of: .clipboard)! + 1)
    }
}

/// Presse-papiers de glisser nommé, jamais le vrai.
@MainActor
struct DragWatcherTests {
    private func detect(_ watcher: inout DragWatcher, _ timestamp: TimeInterval) -> Bool { watcher.startsFileDrag(at: timestamp) }

    @Test func detectsEachFileDragOnce() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.nicolasdeloyer.toolbar.tests.drag.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        var watcher = DragWatcher(pasteboard: pasteboard)
        #expect(!detect(&watcher, 1))
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(filePath: "/tmp/fictif.txt") as NSURL])
        #expect(detect(&watcher, 1.01))
        #expect(!detect(&watcher, 1.02))
        // Glisser de texte : pas de bande de dépôt.
        pasteboard.clearContents()
        pasteboard.setString("texte", forType: .string)
        #expect(!detect(&watcher, 5))
        // Nouveau geste sans fin observée du précédent : reconnu quand même.
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(filePath: "/tmp/autre.txt") as NSURL])
        #expect(detect(&watcher, 9))
    }
}
