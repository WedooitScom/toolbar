import AppKit
import SwiftUI

/// Fenêtres de la languette :
/// - `canvas` dessine toutes les formes et laisse passer les clics hors de la forme visible ;
/// - `band` et `trigger` détectent le pointeur quand la languette est repliée : une bande étroite au bord de l'écran,
///   bien plus haute que la barre, et la barre elle-même ;
/// - `dropZone`, plus haute que la barre, n'existe que pendant un glisser de fichiers venu d'une autre app.
/// La souris n'est donc suivie que pendant que la languette est déployée ; repliée, seuls les glisser sont observés.
@MainActor
final class TabController {
    private let model: TabModel
    private let canvas = EdgePanel()
    /// `ignoresMouseEvents` y est posé : tout le rectangle reçoit le pointeur, même sans rien dessiner.
    private let band = EdgePanel()
    /// `ignoresMouseEvents` n'y est jamais posé : macOS n'envoie le pointeur qu'aux pixels peints, donc à la forme.
    private let trigger = EdgePanel()
    private let bandView = TriggerView(isAccessible: false)
    private let triggerView = TriggerView(isAccessible: true)
    private let music: MusicModel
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
            model.bar.isOnScreen = isVisible
            updateMusic()
            if isVisible {
                place()
                canvas.orderFrontRegardless()
                showTriggers(true)
                if shelf != nil { startWatchingDrags() }
            } else {
                stopWatchingDrags()
                model.collapse()
                canvas.orderOut(nil)
                showTriggers(false)
            }
        }
    }

    /// App au premier plan avant la saisie dans une note, à qui le clavier est rendu.
    private var previousApp: NSRunningApplication?
    private var keyObserver: (any NSObjectProtocol)?

    init(model: TabModel, music: MusicModel, clipboard: ClipboardStore? = nil, shelf: ShelfStore? = nil, notes: NotesModel? = nil, tasks: TasksModel? = nil,
         actions: PanelActions) {
        (self.model, self.music, self.shelf) = (model, music, shelf)
        model.bar.isMusicPlaying = { music.active != nil }

        let host = EdgeHostingView(rootView: TabView(model: model, music: music, actions: actions, clipboard: clipboard, shelf: shelf, notes: notes, tasks: tasks))
        host.sizingOptions = []
        host.onPointerMove = { [weak self] in self?.pointerMoved() }
        canvas.contentView = host
        canvas.ignoresMouseEvents = true

        for (window, view) in [(band, bandView), (trigger, triggerView)] {
            view.onPointer = { [weak self] in self?.pointerOverBar() }
            view.onPress = { [weak self] withPointer in self?.barPressed(withPointer: withPointer) }
            window.contentView = view
        }
        band.ignoresMouseEvents = false

        let zone = DropZoneView()
        zone.onEnter = { [weak self] in self?.receiveDrag() }
        zone.onDrop = { [weak shelf] in shelf?.add($0) }
        zone.onEnd = { [weak self] in self?.endIncomingDrag() }
        dropZone.contentView = zone
        // Imperceptible, même sur un fond blanc.
        dropZone.backgroundColor = NSColor.black.withAlphaComponent(1 / 255)
        dropZone.ignoresMouseEvents = false

        model.isMouseButtonDown = { [weak self] in self?.isMouseButtonDown() ?? false }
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
        followBar()
    }

    /// Écran principal : celui de la barre de menus, et non celui de la fenêtre active.
    private func place() {
        guard let screen = NSScreen.screens.first?.frame else { return }
        // Marge pour le dépassement de l'animation élastique.
        let width = Theme.tabWidth + Theme.drawerWidth + 40
        canvas.setFrame(CGRect(x: screen.maxX - width, y: screen.minY, width: width, height: screen.height),
                        display: true)
        placeTriggers()
        let zone = CGSize(width: Theme.dropZoneWidth, height: min(model.layout.height, screen.height))
        dropZone.setFrame(CGRect(x: screen.maxX - zone.width, y: screen.midY - zone.height / 2, width: zone.width, height: zone.height),
                          display: false)
        model.availableHeight = screen.height
    }

    // MARK: - Barre repliée

    /// Forme, taille, contenu ou état de la barre : les fenêtres de survol et VoiceOver suivent.
    private func followBar() {
        withObservationTracking {
            triggerView.label = model.bar.accessibilityLabel
            placeTriggers()
            updateMusic()
        } onChange: { [weak self] in
            Task { @MainActor in self?.followBar() }
        }
    }

    private func placeTriggers() {
        let layout = model.bar.layout, canvas = canvas.frame
        guard !canvas.isEmpty else { return }
        func place(_ window: NSWindow, _ rect: CGRect) {
            let frame = CGRect(x: canvas.minX + rect.minX, y: canvas.maxY - rect.maxY, width: rect.width, height: rect.height)
            if window.frame != frame { window.setFrame(frame, display: true) }
        }
        place(band, layout.band(in: canvas.size))
        let path = layout.visiblePath(in: canvas.size)
        let box = path.boundingRect.intersection(CGRect(origin: .zero, size: canvas.size)).integral
        place(trigger, box)
        // Repère de la vue : origine en bas à gauche.
        triggerView.show(path.applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -box.minX, ty: box.maxY)).cgPath)
    }

    private func showTriggers(_ isShown: Bool) {
        for window in [trigger, band] { if isShown { window.orderFrontRegardless() } else { window.orderOut(nil) } }
    }

    private func updateMusic() { music.showsDisc = isVisible && model.bar.settings.showsDisc }

    private func pointerOverBar() {
        guard isVisible else { return }
        // Languette masquée pendant le délai : hors de la barre, donc rien ne s'ouvre.
        model.hoverBar(in: canvas.frame.size) { [weak self] in
            if let self, isVisible { pointer } else { CGPoint(x: -1, y: -1) }
        }
    }

    private func barPressed(withPointer: Bool) {
        model.pressBar(at: withPointer ? pointer : nil, in: canvas.frame.size)
    }

    /// Pointeur dans le repère de la languette, origine en haut à gauche.
    private var pointer: CGPoint {
        let location = NSEvent.mouseLocation, frame = canvas.frame
        return CGPoint(x: location.x - frame.minX, y: frame.maxY - location.y)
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
    /// Pour les tests : bande de survol et forme de la barre.
    var triggerWindows: (band: NSWindow, shape: NSWindow) { (band, trigger) }
    var barLabel: String? { triggerView.accessibilityLabel() }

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
            showTriggers(false)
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
            if isVisible { showTriggers(true) }
        }
    }

    private func pointerMoved() {
        // Glisser entrant terminé sans signal de fin (dépôt dans le volet, abandon) : plus aucun bouton enfoncé.
        if isReceivingDrag, !isMouseButtonDown() {
            hideDropZone()
            endIncomingDrag()
        }
        let ignores = !model.pointerMoved(to: pointer, in: canvas.frame.size)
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
    /// Pointeur entré, déplacé ou sorti.
    var onPointer: () -> Void = {}
    /// `true` pour un clic, `false` pour VoiceOver.
    var onPress: (Bool) -> Void = { _ in }
    var label = ""
    private let isAccessible: Bool
    private let shape = CAShapeLayer()

    init(isAccessible: Bool) {
        self.isAccessible = isAccessible
        super.init(frame: .zero)
        wantsLayer = true
        // Le plus petit alpha affichable : assez pour recevoir le pointeur, invisible sur le verre qu'il recouvre.
        shape.fillColor = NSColor.black.withAlphaComponent(1 / 255).cgColor
        layer?.addSublayer(shape)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ path: CGPath) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onPointer() }
    override func mouseMoved(with event: NSEvent) { onPointer() }
    override func mouseExited(with event: NSEvent) { onPointer() }
    override func mouseDown(with event: NSEvent) { onPress(true) }

    override func isAccessibilityElement() -> Bool { isAccessible }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityPerformPress() -> Bool {
        onPress(false)
        return true
    }
}
