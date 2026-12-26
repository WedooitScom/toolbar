import SwiftUI

/// Alertes de limite Claude et Codex. L'autorisation de notifier n'est demandée qu'en activant un interrupteur.
struct AlertsSection: View {
    let model: AppModel
    @AppStorage(LimitAlerts.Kind.session.enabledKey) private var session = LimitAlerts.Kind.session.enabledByDefault
    @AppStorage(LimitAlerts.Kind.week.enabledKey) private var week = LimitAlerts.Kind.week.enabledByDefault
    @AppStorage(LimitAlerts.Kind.codexSession.enabledKey) private var codexSession = LimitAlerts.Kind.codexSession.enabledByDefault
    @AppStorage(LimitAlerts.Kind.codexWeek.enabledKey) private var codexWeek = LimitAlerts.Kind.codexWeek.enabledByDefault
    @AppStorage(LimitAlerts.thresholdKey) private var threshold = LimitAlerts.defaultThreshold

    private var access: NotificationAccess { model.notifications }

    var body: some View {
        Section {
            toggle("Alerte de limite 5 h", isOn: $session, kind: .session)
            toggle("Alerte de limite 7 jours", isOn: $week, kind: .week)
            Stepper("Seuil : \(threshold) %", value: $threshold, in: LimitAlerts.thresholds, step: 5)
            permission
        } header: {
            Text("Alertes de limite Claude")
        } footer: {
            Text("Une notification quand le seuil est atteint, une seule fois par fenêtre, puis une à la réinitialisation. Un clic ouvre la languette sur Claude.")
        }
        Section {
            toggle("Alerte de limite 5 h", isOn: $codexSession, kind: .codexSession)
            toggle("Alerte de limite 7 jours", isOn: $codexWeek, kind: .codexWeek)
        } header: {
            Text("Alertes de limite ChatGPT (Codex)")
        } footer: {
            Text("Même seuil que Claude. Codex CLI ne reçoit ses limites qu’en cours d’usage : l’alerte part au premier relevé au-dessus du seuil. Un clic ouvre la languette sur ChatGPT.")
        }
        .task { await access.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in Task { await access.refresh() } }
    }

    /// Affiché activé seulement si macOS autorise aussi les notifications.
    private func toggle(_ title: LocalizedStringKey, isOn: Binding<Bool>, kind: LimitAlerts.Kind) -> some View {
        Toggle(isOn: Binding { isOn.wrappedValue && access.isAuthorized } set: { enabled in
            isOn.wrappedValue = enabled
            if enabled {
                Task {
                    await access.requestIfNeeded()
                    model.refreshLimitAlerts()
                }
            } else {
                model.limitAlerts.disable(kind)
            }
        }) {
            HStack(spacing: 6) {
                Text(title)
                if access.permission == .notDetermined { Text("à activer").foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder
    private var permission: some View {
        switch access.permission {
        case .notDetermined:
            HStack {
                Text("macOS vous demandera l’autorisation d’afficher des notifications.").foregroundStyle(.secondary)
                Spacer()
                Button("Activer les notifications") {
                    Task {
                        await access.requestIfNeeded()
                        model.refreshLimitAlerts()
                    }
                }
            }
        case .denied:
            HStack {
                Label("Notifications refusées pour Toolbar.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                Spacer()
                Button("Ouvrir Réglages Système") { NSWorkspace.shared.open(SystemNotifier.settingsURL) }
            }
        case .authorized:
            EmptyView()
        }
    }
}

/// Rappel avant réunion : la languette se déploie seule sur le Calendrier.
struct ReminderSection: View {
    let model: AppModel
    @AppStorage(ReminderPlan.enabledKey) private var enabled = true
    @AppStorage(ReminderPlan.leadKey) private var lead = ReminderPlan.defaultLead
    @AppStorage(ReminderPlan.videoOnlyKey) private var videoOnly = false
    /// La barre bleue suit le même choix d'événements, même rappels coupés.
    @AppStorage(BarSettings.meetingKey) private var barShowsMeeting = true

    var body: some View {
        Section {
            Toggle("Rappel avant chaque réunion", isOn: $enabled)
            Picker("Ouvrir la languette", selection: $lead) {
                ForEach(ReminderPlan.leads, id: \.self) { Text("\($0) min avant").tag($0) }
            }
            .disabled(!enabled)
            Toggle("Seulement les événements avec visio", isOn: $videoOnly).disabled(!enabled && !barShowsMeeting)
        } header: {
            Text("Rappel avant réunion")
        } footer: {
            Text("Événements horaires de l’agenda principal, sauf journées entières, annulés et déclinés. Languette masquée : une notification à la place, si elles sont autorisées.")
        }
        .onChange(of: enabled) { model.reminders.reschedule() }
        .onChange(of: lead) { model.reminders.reschedule() }
        .onChange(of: videoOnly) { model.reminders.reschedule() }
    }
}

struct ClipboardSection: View {
    @Bindable var store: ClipboardStore
    @State private var newApp = ""

    var body: some View {
        Section {
            Toggle("Conserver après redémarrage", isOn: $store.persists)
            ForEach(store.excluded, id: \.self) { id in
                HStack {
                    Text(Self.name(id)).lineLimit(1)
                    Spacer()
                    Button("Retirer") { store.excluded.removeAll { $0 == id } }
                }
            }
            HStack {
                TextField("Exclure une app", text: $newApp, prompt: Text("Identifiant, ex. com.exemple.app"))
                    .onSubmit(add)
                Menu("Apps ouvertes") {
                    ForEach(Self.runningApps(), id: \.id) { app in Button(app.name) { exclude(app.id) } }
                }
                .fixedSize()
                Button("Exclure", action: add).disabled(newApp.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Presse-papiers")
        } footer: {
            Text("Désactivé, l’historique reste en mémoire et disparaît à la fermeture ; le désactiver efface la copie enregistrée. Jamais enregistrés : contenus marqués confidentiels ou éphémères, et copies faites dans \(Set(ClipboardFilter.passwordManagers.values).sorted().joined(separator: ", ")).")
        }
    }

    private func add() {
        exclude(newApp.trimmingCharacters(in: .whitespaces))
        newApp = ""
    }

    private func exclude(_ id: String) {
        guard !id.isEmpty, !store.excluded.contains(id) else { return }
        store.excluded.append(id)
    }

    private static func name(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { "\($0.deletingPathExtension().lastPathComponent) (\(id))" } ?? id
    }

    private static func runningApps() -> [(id: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { ($0, app.localizedName ?? $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct ShelfSection: View {
    @Bindable var store: ShelfStore

    var body: some View {
        Section {
            Toggle("Retirer un élément après l’avoir déposé dans une autre app", isOn: $store.removesAfterDrop)
        } header: {
            Text("Étagère")
        } footer: {
            Text("L’étagère garde l’adresse des fichiers, jamais une copie : retirer un élément ne supprime pas le fichier. Elle reste propre à ce Mac.")
        }
    }
}
