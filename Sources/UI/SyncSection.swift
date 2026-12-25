import SwiftUI

/// Réglages > Synchronisation : phrase secrète, état, changement de phrase et arrêt.
struct SyncSection: View {
    let sync: SyncEngine
    @State private var passphrase = ""
    @State private var confirmation = ""
    @State private var isChanging = false
    @State private var notice: String?
    @State private var confirmsStop = false

    private var isValid: Bool { passphrase.count >= SyncCrypto.minimumPassphrase && passphrase == confirmation }

    var body: some View {
        Section {
            if !sync.isICloudAvailable {
                Label("iCloud Drive n’est pas activé sur ce Mac (Réglages Système > Identifiant Apple > iCloud).",
                      systemImage: "icloud.slash")
                    .foregroundStyle(.secondary)
            } else if sync.isEnabled && !sync.needsPassphrase && !isChanging {
                LabeledContent("État", value: sync.statusText)
                HStack {
                    Button("Synchroniser") { Task { await sync.sync() } }.disabled(sync.isBusy)
                    Button("Changer la phrase secrète…") { isChanging = true }
                    Spacer()
                    Button("Arrêter…", role: .destructive) { confirmsStop = true }
                }
            } else {
                if sync.isEnabled, sync.needsPassphrase { Text(sync.statusText).foregroundStyle(.orange) }
                SecureField(isChanging ? "Nouvelle phrase secrète" : "Phrase secrète", text: $passphrase)
                SecureField("Confirmation", text: $confirmation)
                Label("Au moins \(SyncCrypto.minimumPassphrase) caractères. Phrase perdue = notes et réglages synchronisés illisibles : "
                      + "aucune récupération possible. Elle n’est jamais enregistrée.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    if isChanging { Button("Annuler") { reset() } }
                    Spacer()
                    if sync.isBusy { ProgressView().controlSize(.small) }
                    Button(isChanging ? "Rechiffrer" : sync.isEnabled ? "Valider" : "Activer la synchronisation") { submit() }
                        .disabled(!isValid || sync.isBusy)
                }
            }
            if let notice { Label(notice, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        } header: {
            Text("Synchronisation")
        } footer: {
            Text("Notes, radios favorites, apparence, météo, alertes, rappels, exclusions du presse-papiers et connexions "
                 + "Google et Last.fm, chiffrés dans iCloud Drive/Toolbar. Restent sur ce Mac : sortie audio, ouverture de session, "
                 + "notifications, historique du presse-papiers, file d’envoi Last.fm.")
        }
        .confirmationDialog("Arrêter la synchronisation sur ce Mac ?", isPresented: $confirmsStop) {
            Button("Arrêter", role: .destructive) { sync.stop() }
        } message: {
            Text("Les notes et réglages restent sur ce Mac. Le fichier d’iCloud Drive n’est pas modifié ; les autres Macs continuent de l’utiliser.")
        }
    }

    private func submit() {
        let phrase = passphrase
        notice = nil
        Task {
            if isChanging {
                notice = await sync.changePassphrase(to: phrase)
                if notice == nil { reset() }
            } else {
                await sync.enable(passphrase: phrase)
                if sync.isEnabled, !sync.needsPassphrase { reset() }
            }
        }
    }

    private func reset() {
        (passphrase, confirmation, isChanging) = ("", "", false)
    }
}
