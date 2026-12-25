import SwiftUI

/// Réglages > Tâches : Rappels d'Apple ou liste Toolbar, et la liste Rappels utilisée.
struct TasksSection: View {
    @Bindable var tasks: TasksModel
    let reminders: RemindersTaskStore
    @State private var list = ""

    var body: some View {
        Section {
            Picker("Source", selection: $tasks.source) {
                Text("Rappels d’Apple").tag(TasksModel.Source.reminders)
                Text("Liste Toolbar").tag(TasksModel.Source.local)
            }
            if tasks.source == .reminders {
                switch tasks.access {
                case .notDetermined:
                    HStack {
                        Text("Toolbar n’a pas encore accès à Rappels.")
                        Spacer()
                        Button("Activer") { Task { await tasks.activateReminders() } }
                    }
                case .denied:
                    HStack {
                        Text("Accès refusé : la liste Toolbar est utilisée.").foregroundStyle(.orange)
                        Spacer()
                        Button("Ouvrir Réglages Système") { tasks.openPrivacySettings() }
                    }
                case .unavailable:
                    Text("Rappels n’est pas disponible : la liste Toolbar est utilisée.").foregroundStyle(.secondary)
                case .granted:
                    Picker("Liste", selection: $list) {
                        Text("Liste par défaut").tag("")
                        ForEach(reminders.lists, id: \.id) { Text($0.title).tag($0.id) }
                    }
                    .onChange(of: list) { _, id in
                        reminders.selectedList = id.isEmpty ? nil : id
                        Task { await tasks.reload() }
                    }
                }
            }
        } header: {
            Text("Tâches")
        } footer: {
            Text("Rappels suit vos tâches sur tous vos appareils par iCloud. La liste Toolbar est chiffrée avec les notes "
                 + "et suit la synchronisation de Toolbar.")
        }
        .onAppear { list = reminders.selectedList ?? "" }
    }
}
