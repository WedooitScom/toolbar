import AppKit

/// Bande de dépôt au bord droit, plus haute que l'encoche. Elle n'existe que pendant un glisser de fichiers
/// venu d'une autre app : le reste du temps, rien ne couvre le bord de l'écran.
final class DropZoneView: NSView {
    /// Fichiers amenés sur la bande : la languette se déploie sur l'Étagère.
    var onEnter: () -> Void = {}
    /// Dépôt sur la bande elle-même : les fichiers vont sur l'étagère.
    var onDrop: ([URL]) -> Void = { _ in }
    var onEnd: () -> Void = {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes(ShelfDrop.types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let operation = Self.operation(for: sender)
        if !operation.isEmpty { onEnter() }
        return operation
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { Self.operation(for: sender) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = ShelfDrop.urls(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop(urls)
        return true
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) { onEnd() }

    private static func operation(for sender: any NSDraggingInfo) -> NSDragOperation {
        ShelfDrop.hasFiles(sender.draggingPasteboard) ? ShelfDrop.operation(for: sender.draggingSourceOperationMask) : []
    }

    override func isAccessibilityElement() -> Bool { false }
}

/// Repère le début d'un glisser de fichiers dans une autre app, sans lire son contenu : le compteur du presse-papiers
/// de glisser change, et ses types annoncent des fichiers.
@MainActor
struct DragWatcher {
    private let pasteboard: NSPasteboard
    private var changeCount: Int
    /// Événements déjà examinés dans le geste en cours : un glisser de fichiers remplit son presse-papiers dès ses
    /// premiers mouvements, le reste d'un long geste (sélection, déplacement de fenêtre) n'est plus examiné.
    private var checks = 0
    private var lastEvent: TimeInterval = 0
    static let checksPerGesture = 20

    init(pasteboard: NSPasteboard = NSPasteboard(name: .drag)) {
        self.pasteboard = pasteboard
        changeCount = pasteboard.changeCount
    }

    /// `true` une seule fois par glisser, si des fichiers sont glissés. `timestamp` : celui de l'événement ; après une
    /// pause, c'est un nouveau geste, même si la fin du précédent n'a pas été vue (un glisser la garde parfois pour lui).
    mutating func startsFileDrag(at timestamp: TimeInterval) -> Bool {
        if timestamp - lastEvent > 0.3 { checks = 0 }
        lastEvent = timestamp
        guard checks < Self.checksPerGesture else { return false }
        checks += 1
        let count = pasteboard.changeCount
        guard count != changeCount else { return false }
        changeCount = count
        checks = Self.checksPerGesture
        return pasteboard.types?.contains(.fileURL) == true
    }

    /// Bouton relâché : le prochain geste sera examiné.
    mutating func gestureEnded() { checks = 0 }
}
