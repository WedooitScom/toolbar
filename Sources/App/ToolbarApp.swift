import SwiftUI
import UserNotifications

public struct ToolbarApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    public init() {}

    public var body: some Scene {
        MenuBarExtra {
            AppMenu(delegate: delegate)
        } label: {
            MenuBarLabel(limits: delegate.model.panel.limits.limits, music: delegate.model.music)
        }
    }
}

private struct AppMenu: View {
    @Bindable var delegate: AppDelegate

    var body: some View {
        Toggle("Afficher la languette", isOn: $delegate.isTabVisible)
        Divider()
        Button("Actualiser") { Task { await delegate.model.refreshEverything() } }
            .disabled(delegate.model.panel.isRefreshing)
        Button("Réglages…") { delegate.openSettings() }
        Divider()
        Button("Quitter Toolbar") { NSApp.terminate(nil) }
    }
}

@MainActor @Observable
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let visibilityKey = "isTabVisible"

    let model = AppModel()
    var isTabVisible = UserDefaults.standard.object(forKey: visibilityKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isTabVisible, forKey: Self.visibilityKey)
            tabController?.isVisible = isTabVisible
        }
    }

    @ObservationIgnored private var tabController: TabController?
    @ObservationIgnored private var settingsWindow: NSWindow?

    @ObservationIgnored private lazy var notificationRouter = NotificationRouter { [weak self] in self?.model.open($0) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = notificationRouter
        model.isTabVisible = { [weak self] in self?.isTabVisible ?? false }
        let controller = TabController(model: model.tab, music: model.music, clipboard: model.clipboard, shelf: model.shelf, notes: model.notes, tasks: model.tasks, actions: PanelActions(
            refresh: { [model] in Task { await model.refreshEverything() } },
            connectGoogle: { [model] in model.connectGoogle() },
            cancelConnection: { [model] in model.cancelConnection() },
            openSettings: { [weak self] in self?.openSettings() },
            openLink: { if GoogleLinks.isSecure($0) { NSWorkspace.shared.open($0) } },
            copyClip: { [model] in model.clipboard.copy($0, to: .general) },
            revealFile: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
            openFile: { NSWorkspace.shared.open($0) },
            copyNote: { [model] in model.notes.copyAll(to: .general) },
            exportNotes: { [weak self] in self?.exportNotes() }))
        controller.isVisible = isTabVisible
        tabController = controller
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.notes.flush()
    }

    /// Export en clair, choisi par l'utilisateur : la sauvegarde chiffrée ne se lit pas sur un autre Mac.
    func exportNotes() {
        let panel = NSSavePanel()
        panel.title = String(localized: "Exporter les notes")
        panel.nameFieldStringValue = String(localized: "Notes Toolbar.txt")
        panel.allowedContentTypes = [.plainText]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? Data(model.notes.exportText.utf8).write(to: url)
    }

    /// Fenêtre gérée ici car la scène `Settings` ne peut pas être ouverte depuis un panneau AppKit.
    func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = String(localized: "Réglages de Toolbar")
            window.styleMask = [.titled, .closable, .resizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
        // Visible même si macOS refuse d'activer l'app.
        settingsWindow?.orderFrontRegardless()
    }
}
