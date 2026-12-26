import SwiftUI

struct LastFMSection: View {
    @Bindable var lastfm: LastFMModel
    @State private var key = ""
    /// Dernière clé enregistrée reprise dans le champ.
    @State private var loadedKey = ""
    @State private var secret = ""
    /// Synchronisation active : la déconnexion vaut pour tous les Macs.
    var isSynced = false
    @State private var confirmsDisconnect = false

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedSecret: String { secret.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var savedKey: String { lastfm.credentials?.key ?? "" }
    private var canSave: Bool { !trimmedKey.isEmpty && (!trimmedSecret.isEmpty || trimmedKey == savedKey) && hasChanges }
    private var hasChanges: Bool { trimmedKey != savedKey || !trimmedSecret.isEmpty }

    var body: some View {
        Section {
            TextField("Clé API", text: $key)
            SecureField("Secret partagé", text: $secret, prompt: lastfm.credentials == nil ? nil : Text("Enregistré"))
            HStack {
                Link("Créer une clé API", destination: URL(string: "https://www.last.fm/api/account/create")!)
                Spacer()
                Button("Enregistrer") {
                    lastfm.configure(key: trimmedKey, secret: trimmedSecret)
                    secret = ""
                }
                .disabled(!canSave || lastfm.isConnecting)
            }
            HStack {
                Text(status)
                Spacer()
                account
            }
            if let notice = lastfm.notice { Label(notice, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            Toggle("Envoyer mes écoutes à Last.fm", isOn: $lastfm.isEnabled)
            Group {
                Toggle("Écoutes de ce Mac", isOn: $lastfm.sendsMac)
                Toggle("Écoutes de la KEF", isOn: $lastfm.sendsKef)
            }
            .disabled(!lastfm.isEnabled)
            if lastfm.pendingCount > 0 { LabeledContent("Écoutes en attente", value: String(lastfm.pendingCount)) }
        } header: {
            Text("Last.fm")
        } footer: {
            Text("La clé, le secret et la session sont conservés dans le Trousseau.")
        }
        // Rappelé à chaque retour sur l'onglet : une saisie en cours reste.
        .onChange(of: savedKey, initial: true) { _, saved in
            if saved != loadedKey { (key, loadedKey) = (saved, saved) }
        }
    }

    private var status: String {
        if lastfm.isConnecting { return String(localized: "Autorisation en attente dans le navigateur…") }
        guard lastfm.credentials != nil else { return String(localized: "Non configuré") }
        guard lastfm.isConnected else { return String(localized: "Non connecté") }
        return lastfm.needsReconnection ? String(localized: "Session expirée") : String(localized: "Connecté : \(lastfm.credentials?.user ?? "")")
    }

    @ViewBuilder
    private var account: some View {
        if lastfm.isConnecting {
            Button("Annuler") { lastfm.cancelConnection() }
        } else {
            if lastfm.isConnected {
                Button("Se déconnecter") { if isSynced { confirmsDisconnect = true } else { lastfm.disconnect() } }
                    .confirmationDialog("Se déconnecter de Last.fm sur tous vos Macs ?", isPresented: $confirmsDisconnect) {
                        Button("Se déconnecter partout", role: .destructive) { lastfm.disconnect() }
                    } message: {
                        Text("La synchronisation est active : la déconnexion s’applique aussi aux autres Macs.")
                    }
            }
            if !lastfm.isConnected || lastfm.needsReconnection {
                Button(lastfm.isConnected ? "Se reconnecter" : "Se connecter") { lastfm.connect { NSWorkspace.shared.open($0) } }
                    .disabled(lastfm.credentials == nil || hasChanges)
            }
        }
    }
}
