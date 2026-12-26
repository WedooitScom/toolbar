import AppKit
import SwiftUI

/// Fenêtres de la languette :
/// - `canvas` dessine toutes les formes et laisse passer les clics hors de la forme visible ;
/// - `trigger`, de la taille de l'encoche, détecte le pointeur quand la languette est repliée ;
/// - `dropZone`, plus haute que l'encoche, n'existe que pendant un glisser de fichiers venu d'une autre app.
/// La souris n'est donc suivie que pendant que la languette est déployée ; repliée, seuls les glisser sont observés.
@MainActor
final class TabController {
    private let model: TabModel
    private let canvas = EdgePanel()
    private let trigger = EdgePanel()
    private let dropZone = EdgePanel()
    private var monitors: [Any] = []
    /// Début et fin des glisser des autres apps, tant que la languette est affichée.
    private var dragMonitors: [Any] = []
    /// Pointeur déplacé sans bouton pendant que la bande de dépôt est là : le glisser est fini.
    private var dropZoneMonitor: Any?
    private var dragWatcher = DragWatcher()
    /// Glisser entrant qui a déployé la languette.
    private var isReceivingDrag = false
    private let shelf: ShelfStore?
    /// Bouton gauche enfoncé : tant qu'il l'est, le glisser continue. Remplaçable pour les tests.
    var isMouseButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    private var screenObserver: (any NSObjectProtocol)?

    var isVisible = false {
        didSet {
            guard isVisible != oldValue else { return }
            if isVisible {
                place()
                canvas.orderFrontRegardless()
                trigger.orderFrontRegardless()
                if shelf != nil { startWatchingDrags() }
            } else {
                stopWatchingDrags()
                model.collapse()
                canvas.orderOut(nil)
                trigger.orderOut(nil)
            }
        }
    }

    /// App au premier plan avant la saisie dans une note, à qui le clavier est rendu.
    private var previousApp: NSRunningApplication?
    private var keyObserver: (any NSObjectProtocol)?

    init(model: TabModel, music: MusicModel, clipboard: ClipboardStore? = nil, shelf: ShelfStore? = nil, notes: NotesModel? = nil, tasks: TasksModel? = nil,
         actions: PanelActions) {
        self.model = model
        self.shelf = shelf

        let host = EdgeHostingView(rootView: TabView(model: model, music: music, actions: actions, clipboard: clipboard, shelf: shelf, notes: notes, tasks: tasks))
        host.sizingOptions = []
        host.onPointerMove = { [weak self] in self?.pointerMoved() }
        canvas.contentView = host
        canvas.ignoresMouseEvents = true

        let triggerView = TriggerView()
        triggerView.onActivate = { [weak model] withPointer in model?.expand(withPointer: withPointer) }
        trigger.contentView = triggerView
        // Presque transparent : une fenêtre totalement vide ne recevrait pas le pointeur.
        trigger.backgroundColor = NSColor.black.withAlphaComponent(0.02)
        trigger.ignoresMouseEvents = false

        let zone = DropZoneView()
        zone.onEnter = { [weak self] in self?.receiveDrag() }
        zone.onDrop = { [weak shelf] in shelf?.add($0) }
        zone.onEnd = { [weak self] in self?.endIncomingDrag() }
        dropZone.contentView = zone
        dropZone.backgroundColor = NSColor.black.withAlphaComponent(0.02)
        dropZone.ignoresMouseEvents = false

        model.onExpansionChange = { [weak self] in self?.expansionChanged($0) }
        model.onEditingChange = { [weak self] in self?.editingChanged($0) }
        model.onDragEnd = { [weak self] in self?.pointerMoved() }
        // Clic dans une autre app pendant la saisie : elle reprend le clavier, la saisie s'arrête.
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: canvas, queue: .main) { [weak model] _ in
            MainActor.assumeIsolated { model?.endEditing() }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    /// Écran principal : celui de la barre de menus, et non celui de la fenêtre active.
    private func place() {
        guard let screen = NSScreen.screens.first?.frame else { return }
        // Marge pour le dépassement de l'animation élastique.
        let width = Theme.tabWidth + Theme.drawerWidth + 40
        canvas.setFrame(CGRect(x: screen.maxX - width, y: screen.minY, width: width, height: screen.height),
                        display: true)
        let notch = Theme.notchSize
        trigger.setFrame(CGRect(x: screen.maxX - notch.width, y: screen.midY - notch.height / 2,
                                width: notch.width, height: notch.height), display: true)
        let zone = CGSize(width: Theme.dropZoneWidth, height: min(model.layout.height, screen.height))
        dropZone.setFrame(CGRect(x: screen.maxX - zone.width, y: screen.midY - zone.height / 2, width: zone.width, height: zone.height),
                          display: false)
        model.availableHeight = screen.height
    }

    /// Le panneau ne devient clé que pour taper dans une note, sans activer l'app.
    private func editingChanged(_ isEditing: Bool) {
        if isEditing {
            let front = NSWorkspace.shared.frontmostApplication
            previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
            canvas.allowsKey = true
            canvas.makeKeyAndOrderFront(nil)
        } else {
            let wasKey = canvas.isKeyWindow
            canvas.makeFirstResponder(nil)
            canvas.allowsKey = false
            if wasKey { canvas.resignKey() }
            if wasKey, let previousApp, !previousApp.isTerminated { previousApp.activate() }
            previousApp = nil
        }
    }

    /// Pour les tests : le panneau de la languette.
    var canvasWindow: NSWindow { canvas }
    /// Pour les tests : la bande de dépôt, visible seulement pendant un glisser de fichiers.
    var dropZoneWindow: NSWindow { dropZone }

    // MARK: - Glisser de fichiers vers l'étagère

    /// Les événements de souris des autres apps n'exigent pas l'autorisation Accessibilité.
    private func startWatchingDrags() {
        guard dragMonitors.isEmpty else { return }
        dragWatcher = DragWatcher()
        let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            let (type, timestamp) = (event.type, event.timestamp)
            MainActor.assumeIsolated { self?.otherAppDragged(type, at: timestamp) }
        }
        dragMonitors = [global].compactMap { $0 }
    }

    private func stopWatchingDrags() {
        dragMonitors.forEach(NSEvent.removeMonitor)
        dragMonitors = []
        hideDropZone()
        endIncomingDrag()
    }

    private func otherAppDragged(_ type: NSEvent.EventType, at timestamp: TimeInterval) {
        switch type {
        case .leftMouseDragged: if dragWatcher.startsFileDrag(at: timestamp) { showDropZone() }
        case .leftMouseUp:
            dragWatcher.gestureEnded()
            hideDropZone()
            endIncomingDrag()
        default: break
        }
    }

    func showDropZone() {
        guard isVisible, !dropZone.isVisible else { return }
        dropZone.orderFrontRegardless()
        // Un glisser abandonné sans relâcher au-dessus d'une app peut ne pas envoyer de fin : le premier
        // mouvement sans bouton la remplace.
        dropZoneMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMovedDuringDrag() }
        }
    }

    private func hideDropZone() {
        if let dropZoneMonitor { NSEvent.removeMonitor(dropZoneMonitor) }
        dropZoneMonitor = nil
        dropZone.orderOut(nil)
    }

    private func mouseMovedDuringDrag() {
        guard !isMouseButtonDown() else { return }
        hideDropZone()
        endIncomingDrag()
    }

    private func receiveDrag() {
        isReceivingDrag = true
        model.receiveDrag()
    }

    private func endIncomingDrag() {
        guard isReceivingDrag else { return }
        isReceivingDrag = false
        model.endDrag()
    }

    private func expansionChanged(_ isExpanded: Bool) {
        if isExpanded {
            trigger.orderOut(nil)
            // Les événements de souris, contrairement au clavier, n'exigent pas l'autorisation Accessibilité.
            let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                MainActor.assumeIsolated { self?.pointerMoved() }
            }
            let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                MainActor.assumeIsolated { self?.pointerMoved() }
                return event
            }
            monitors = [global, local].compactMap { $0 }
            pointerMoved()
        } else {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
            canvas.ignoresMouseEvents = true
            if isVisible { trigger.orderFrontRegardless() }
        }
    }

    private func pointerMoved() {
        // Glisser entrant terminé sans signal de fin (dépôt dans le volet, abandon) : plus aucun bouton enfoncé.
        if isReceivingDrag, !isMouseButtonDown() {
            hideDropZone()
            endIncomingDrag()
        }
        let location = NSEvent.mouseLocation
        let frame = canvas.frame
        let point = CGPoint(x: location.x - frame.minX, y: frame.maxY - location.y)
        let ignores = !model.pointerMoved(to: point, in: frame.size)
        if canvas.ignoresMouseEvents != ignores { canvas.ignoresMouseEvents = ignores }
    }
}

/// Panneau transparent qui ne devient jamais actif et n'active jamais l'app.
final class EdgePanel: NSPanel {
    /// Seulement pendant la saisie d'une note.
    var allowsKey = false

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    /// Autorise la pleine hauteur d'écran, barre de menus comprise.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class EdgeHostingView<Content: View>: NSHostingView<Content> {
    var onPointerMove: () -> Void = {}
    private var pointerArea: NSTrackingArea?

    /// L'app est en arrière-plan : le premier clic doit agir, pas seulement l'activer.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onPointerMove()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPointerMove()
    }
}

private final class TriggerView: NSView {
    /// `true` si l'ouverture vient du pointeur, `false` si elle vient de VoiceOver.
    var onActivate: (Bool) -> Void = { _ in }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onActivate(true) }
    override func mouseDown(with event: NSEvent) { onActivate(true) }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { String(localized: "Déployer la languette Toolbar") }
    override func accessibilityPerformPress() -> Bool {
        onActivate(false)
        return true
    }
}
