import SwiftUI

/// Onglets des Réglages, dans l'ordre d'affichage.
enum SettingsTab: String, CaseIterable {
    case general, bar, alerts, panels, music, accounts

    /// Dernier onglet affiché, propre à ce Mac.
    static let key = "settingsTab"

    static func last(in defaults: UserDefaults) -> SettingsTab {
        defaults.string(forKey: key).flatMap(SettingsTab.init) ?? .general
    }

    var title: String {
        switch self {
        case .general: String(localized: "Général")
        case .bar: String(localized: "Barre")
        case .alerts: String(localized: "Alertes")
        case .panels: String(localized: "Volets")
        case .music: String(localized: "Musique")
        case .accounts: String(localized: "Comptes")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .bar: "rectangle.righthalf.inset.filled"
        case .alerts: "bell"
        case .panels: "tray.full"
        case .music: "music.note"
        case .accounts: "person.crop.circle"
        }
    }
}

/// Contenu d'un onglet.
struct SettingsView: View {
    let tab: SettingsTab
    let model: AppModel

    var body: some View {
        Form {
            switch tab {
            case .general:
                GeneralSection()
                AppearanceSection()
                ClaudePathSection(model: model)
            case .bar:
                BarSection()
            case .alerts:
                AlertsSection(model: model)
                ReminderSection(model: model)
            case .panels:
                TasksSection(tasks: model.tasks, reminders: model.reminderStore)
                WeatherSection(model: model)
                ClipboardSection(store: model.clipboard)
                ShelfSection(store: model.shelf)
            case .music:
                MusicSection(music: model.music)
                LastFMSection(lastfm: model.music.lastfm, isSynced: model.sync.isEnabled)
            case .accounts:
                GoogleAccountSection(model: model)
                SyncSection(sync: model.sync)
            }
        }
        .formStyle(.grouped)
    }
}

/// Onglets natifs : icônes dans la barre d'outils, titre de la fenêtre pris sur l'onglet.
/// Chaque onglet garde sa vue, donc la saisie en cours, quand on en change.
final class SettingsTabs: NSTabViewController {
    private let defaults: UserDefaults

    init(model: AppModel, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init(nibName: nil, bundle: nil)
        let last = SettingsTab.last(in: defaults)
        tabStyle = .toolbar
        transitionOptions = []
        for tab in SettingsTab.allCases {
            let content = NSHostingController(rootView: SettingsView(tab: tab, model: model).defaultAppStorage(defaults))
            // La taille reste celle de la fenêtre, quel que soit l'onglet.
            content.sizingOptions = []
            content.title = tab.title
            let item = NSTabViewItem(viewController: content)
            item.identifier = tab.rawValue
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)
            addTabViewItem(item)
        }
        select(last)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func select(_ tab: SettingsTab) {
        selectedTabViewItemIndex = SettingsTab.allCases.firstIndex(of: tab)!
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        guard let id = tabViewItem?.identifier as? String else { return }
        defaults.set(id, forKey: SettingsTab.key)
    }

    func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: self)
        window.styleMask = [.titled, .closable, .resizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 520, height: 360)
        // Barre d'onglets comprise, la fenêtre tient sur un petit écran.
        let available = (NSScreen.main?.visibleFrame.height ?? 800) - 100
        window.setContentSize(NSSize(width: 600, height: min(600, available)))
        window.center()
        return window
    }
}

private struct ClaudePathSection: View {
    let model: AppModel
    @AppStorage(ClaudeUsageCommand.pathKey) private var claudePath = ""

    var body: some View {
        Section("Limites Claude") {
            TextField("Chemin de claude", text: $claudePath,
                      prompt: Text(ClaudeUsageCommand.configured(path: "").executable ?? String(localized: "Introuvable")))
                .onSubmit { model.refreshLimits(ifOlderThan: 0) }
        }
    }
}

/// Client OAuth et compte Google.
private struct GoogleAccountSection: View {
    let model: AppModel
    @State private var clientID = ""
    /// Dernière valeur enregistrée reprise dans le champ.
    @State private var loadedID = ""
    @State private var clientSecret = ""
    @State private var confirmsDisconnect = false

    private var trimmedID: String { clientID.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedSecret: String { clientSecret.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasChanges: Bool { trimmedID != model.google.clientID || !trimmedSecret.isEmpty }

    var body: some View {
        Section {
            TextField("ID client", text: $clientID)
            SecureField("Code secret du client", text: $clientSecret,
                        prompt: model.google.isConfigured ? Text("Enregistré") : nil)
            HStack {
                Link("Ouvrir la console Google", destination: URL(string: "https://console.cloud.google.com/auth/clients")!)
                Spacer()
                Button("Enregistrer") {
                    Task {
                        await model.saveGoogleClient(id: trimmedID, secret: trimmedSecret)
                        clientSecret = ""
                    }
                }
                .disabled(trimmedID.isEmpty || !hasChanges || model.panel.isConnecting)
            }
        } header: {
            Text("Client OAuth Google")
        } footer: {
            Text("Application de type « Desktop app ». Les valeurs sont conservées dans le Trousseau. La marche à suivre est dans docs/GOOGLE_SETUP.md.")
        }
        // Rappelé à chaque retour sur l'onglet : une saisie en cours reste.
        .onChange(of: model.google.clientID, initial: true) { _, saved in
            if saved != loadedID { (clientID, loadedID) = (saved, saved) }
        }

        Section("Compte") {
            HStack {
                Text(status)
                Spacer()
                accountButton
            }
            if let notice = model.panel.googleNotice {
                Label(notice, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
    }

    private var status: String {
        if model.panel.isConnecting { return String(localized: "Autorisation en attente dans le navigateur…") }
        if !model.google.isConfigured { return String(localized: "Non configuré") }
        if model.google.isExpired { return String(localized: "Session expirée") }
        return model.google.isConnected ? String(localized: "Connecté") : String(localized: "Non connecté")
    }

    @ViewBuilder
    private var accountButton: some View {
        if model.panel.isConnecting {
            Button("Annuler") { model.cancelConnection() }
        } else {
            if model.google.isConnected {
                Button("Se déconnecter") {
                    if model.sync.isEnabled { confirmsDisconnect = true } else { Task { await model.disconnectGoogle() } }
                }
                .confirmationDialog("Se déconnecter de Google sur tous vos Macs ?", isPresented: $confirmsDisconnect) {
                    Button("Se déconnecter partout", role: .destructive) { Task { await model.disconnectGoogle() } }
                } message: {
                    Text("La synchronisation est active : la déconnexion s’applique aussi aux autres Macs.")
                }
            }
            if !model.google.isConnected || model.google.isExpired {
                Button(model.google.isExpired ? "Se reconnecter" : "Se connecter") { model.connectGoogle() }
                    .disabled(!model.google.isConfigured || hasChanges)
            }
        }
    }
}
