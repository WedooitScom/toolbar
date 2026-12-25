import ServiceManagement
import SwiftUI

struct GeneralSection: View {
    @State private var loginItem = LoginItem()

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
        }
        .onAppear { loginItem.refresh() }
        // La fenêtre est conservée entre deux ouvertures.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in loginItem.refresh() }
    }
}
