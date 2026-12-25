import ServiceManagement
import SwiftUI

struct GeneralSection: View {
    @State private var loginItem = LoginItem()
    @State private var language = AppLanguage.atLaunch

    var body: some View {
        Section("Général") {
            Toggle("Lancer à l’ouverture de session", isOn: Binding { loginItem.isOn } set: { loginItem.set($0) })
            if loginItem.status == .requiresApproval {
                HStack {
                    Text("macOS attend votre accord dans Réglages Système.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Ouvrir Réglages Système") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            if let problem = loginItem.problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            // Les noms des langues ne se traduisent pas : chacun reconnaît la sienne.
            Picker(selection: $language) {
                Text("Système").tag(AppLanguage.system)
                Text(verbatim: "Français").tag(AppLanguage.french)
                Text(verbatim: "English").tag(AppLanguage.english)
            } label: {
                Text(verbatim: "Langue / Language")
            }
            .onChange(of: language) { _, chosen in AppLanguage.store(chosen, in: .standard) }
            if language != AppLanguage.atLaunch {
                HStack {
                    Text("La langue change au prochain lancement.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Relancer maintenant") { AppLanguage.relaunch() }
                }
            }
        }
        .onAppear { loginItem.refresh() }
        // La fenêtre est conservée entre deux ouvertures.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in loginItem.refresh() }
    }
}
