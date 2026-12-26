import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @State private var clientID = ""
    @State private var clientSecret = ""
    @AppStorage(ClaudeUsageCommand.pathKey) private var claudePath = ""
    @State private var confirmsDisconnect = false

    private var trimmedID: String { clientID.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedSecret: String { clientSecret.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasChanges: Bool { trimmedID != model.google.clientID || !trimmedSecret.isEmpty }

    var body: some View {
        Form {
            GeneralSection()
            SyncSection(sync: model.sync)
            TasksSection(tasks: model.tasks, reminders: model.reminderStore)
            AppearanceSection()
            BarSection()
            AlertsSection(model: model)
            ReminderSection(model: model)
            ClipboardSection(store: model.clipboard)
            ShelfSection(store: model.shelf)

            WeatherSection(model: model)
            MusicSection(music: model.music)
            LastFMSection(lastfm: model.music.lastfm, isSynced: model.sync.isEnabled)

            Section("Limites Claude") {
                TextField("Chemin de claude", text: $claudePath,
                          prompt: Text(ClaudeUsageCommand.configured(path: "").executable ?? String(localized: "Introuvable")))
                    .onSubmit { model.refreshLimits(ifOlderThan: 0) }
            }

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
        .formStyle(.grouped)
        .frame(minWidth: 480, idealWidth: 480, minHeight: 400, idealHeight: 640)
        .onChange(of: model.google.clientID, initial: true) { _, saved in clientID = saved }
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
