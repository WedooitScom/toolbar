import AppKit
import SwiftUI

/// Fenêtres de la languette :
/// - `canvas` dessine toutes les formes et laisse passer les clics hors de la forme visible ;
/// - `trigger`, de la taille de l'encoche, détecte le pointeur quand la languette est repliée.
/// La souris n'est donc suivie que pendant que la languette est déployée.
@MainActor
final class TabController {
    private let model: TabModel
    private let canvas = EdgePanel()
    private let trigger = EdgePanel()
    private var monitors: [Any] = []
    private var screenObserver: (any NSObjectProtocol)?

    var isVisible = false {
        didSet {
            guard isVisible != oldValue else { return }
            if isVisible {
                place()
                canvas.orderFrontRegardless()
                trigger.orderFrontRegardless()
            } else {
                model.collapse()
                canvas.orderOut(nil)
                trigger.orderOut(nil)
            }
        }
    }

    /// App au premier plan avant la saisie dans une note, à qui le clavier est rendu.
    private var previousApp: NSRunningApplication?
    private var keyObserver: (any NSObjectProtocol)?

    init(model: TabModel, music: MusicModel, clipboard: ClipboardStore? = nil, notes: NotesModel? = nil, tasks: TasksModel? = nil, actions: PanelActions) {
        self.model = model

        let host = EdgeHostingView(rootView: TabView(model: model, music: music, actions: actions, clipboard: clipboard, notes: notes, tasks: tasks))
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

        model.onExpansionChange = { [weak self] in self?.expansionChanged($0) }
        model.onEditingChange = { [weak self] in self?.editingChanged($0) }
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
