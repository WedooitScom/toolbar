import SwiftUI

/// Volet de détail d'un élément de la pile.
struct DrawerView: View {
    let item: TabItem
    let model: TabModel
    let music: MusicModel
    var clipboard: ClipboardStore?
    var shelf: ShelfStore?
    var notes: NotesModel?
    var tasks: TasksModel?
    let actions: PanelActions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(Theme.drawerTitle).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer()
                if let (title, url) = serviceLink { ServiceLink(title: title) { actions.openLink(url) } }
                pin
            }
            content
        }
        .font(Theme.drawerBody)
        .padding(Theme.drawerPadding)
    }

    private var title: String {
        switch item {
        case .claude: "Claude"
        case .codex: "ChatGPT"
        case .weather: model.panel.weather.place?.name ?? String(localized: "Météo")
        case .mail: "Gmail"
        case .agenda: String(localized: "Calendrier")
        case .music: String(localized: "Musique")
        case .clipboard: String(localized: "Presse-papiers")
        case .shelf: String(localized: "Étagère")
        case .notes: String(localized: "Notes")
        case .tasks: String(localized: "Tâches")
        }
    }

    private var serviceLink: (String, URL)? {
        switch item {
        case .mail: if case .loaded(let mail) = model.panel.mail, let url = mail.link { (String(localized: "Ouvrir Gmail"), url) } else { nil }
        case .agenda: if case .loaded(let agenda) = model.panel.agenda, let url = agenda.link { (String(localized: "Ouvrir l’agenda"), url) } else { nil }
        default: nil
        }
    }

    /// La réunion rejointe n'est plus signalée par la barre.
    private func join(_ event: AgendaEvent) {
        if let key = ReminderPlan.key(event) { model.bar.dismiss(key) }
    }

    private var pin: some View {
        Button { model.isPinned.toggle() } label: {
            Image(systemName: model.isPinned ? "pin.fill" : "pin")
                .font(Theme.drawerBody)
                .foregroundStyle(model.isPinned ? Theme.onSelection : Theme.primary)
                .frame(width: 24, height: 24)
                .background { GlassChip(shape: .circle, isSelected: model.isPinned) }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.isPinned ? "Ne plus garder ouvert" : "Garder ouvert")
    }

    @ViewBuilder
    private var content: some View {
        switch item {
        case .claude:
            ClaudeDetail(model: model)
        case .codex:
            CodexDetail(model: model)
        case .weather:
            WeatherDetail(state: model.panel.weather, actions: actions)
        case .mail:
            GoogleDetail(section: model.panel.mail, panel: model.panel, actions: actions, content: { MailDetail(mail: $0, open: actions.openLink) })
        case .agenda:
            if let reminder = model.reminder { ReminderCard(reminder: reminder, model: model, open: actions.openLink) }
            GoogleDetail(section: model.panel.agenda, panel: model.panel, actions: actions, content: { AgendaDetail(agenda: $0, open: actions.openLink, onJoin: join) })
        case .music:
            MusicDetail(music: music)
        case .clipboard:
            if let clipboard { ClipboardDetail(store: clipboard, copy: actions.copyClip) }
        case .shelf:
            if let shelf { ShelfDetail(store: shelf, tab: model, actions: actions) }
        case .notes:
            if let notes { NotesDetail(model: notes, tab: model, actions: actions) }
        case .tasks:
            if let tasks { TasksDetail(model: tasks, tab: model) }
        }
    }
}

struct DrawerNote: View {
    let text: Text
    init(_ key: LocalizedStringKey) { text = Text(key) }
    /// Message déjà rédigé (erreur, état) : affiché tel quel.
    @_disfavoredOverload init(_ text: String) { self.text = Text(text) }

    var body: some View {
        text.foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Bouton en capsule de verre.
struct DrawerButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background { GlassChip(shape: .capsule) }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

private struct BigNumber: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(Theme.drawerNumber).lineLimit(1)
            Text(label).font(Theme.drawerDetail).foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// États communs à Gmail et Calendrier ; seul le contenu chargé diffère.
private struct GoogleDetail<Value: Equatable & Sendable, Content: View>: View {
    let section: GoogleSection<Value>
    let panel: PanelState
    let actions: PanelActions
    let content: (Value) -> Content

    var body: some View {
        switch section {
        case .loaded(let value): content(value)
        case .loading: DrawerNote("Chargement…")
        case .notConfigured:
            DrawerNote("Google n’est pas configuré.")
            DrawerButton(title: "Ouvrir les réglages", action: { actions.openSettings(.accounts) })
        case .disconnected: connection("Compte non connecté.", "Se connecter")
        case .expired: connection("Session expirée.", "Se reconnecter")
        case .failed(let message):
            warning(message)
            DrawerButton(title: "Réessayer", action: actions.refresh)
        }
    }

    @ViewBuilder
    private func connection(_ message: LocalizedStringKey, _ title: LocalizedStringKey) -> some View {
        if panel.isConnecting {
            DrawerNote("Autorisation en attente dans le navigateur…")
            DrawerButton(title: "Annuler", action: actions.cancelConnection)
        } else {
            if let notice = panel.googleNotice { warning(notice) } else { DrawerNote(message) }
            DrawerButton(title: title, action: actions.connectGoogle)
        }
    }

    private func warning(_ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
        }
    }
}

private struct MailDetail: View {
    let mail: MailSummary
    let open: (URL) -> Void

    var body: some View {
        BigNumber(value: Format.full(mail.unread), label: mail.unread > 1 ? String(localized: "Non lus") : String(localized: "Non lu"))
        if !mail.messages.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(mail.messages.enumerated()), id: \.offset) { row($1) }
            }
        } else if let latest = mail.latest {
            VStack(alignment: .leading, spacing: 2) {
                Text("Dernier reçu").font(Theme.drawerDetail).foregroundStyle(Theme.secondary)
                row(latest)
            }
        } else {
            Text("Boîte de réception vide").foregroundStyle(Theme.secondary)
        }
    }

    private func row(_ message: MailSummary.Message) -> some View {
        LinkRow(title: message.subject.isEmpty ? String(localized: "(sans objet)") : message.subject, detail: message.sender,
                trailing: message.date.map { Format.received($0) }, hint: String(localized: "Ouvre la conversation dans Gmail"), url: message.link, open: open)
    }
}

private struct AgendaDetail: View {
    let agenda: AgendaSummary
    let open: (URL) -> Void
    let onJoin: (AgendaEvent) -> Void

    var body: some View {
        if let current = agenda.current {
            group("En cours") {
                row(current, current.isAllDay ? String(localized: "Toute la journée") : String(localized: "Jusqu’à \(Format.time(current.end))"))
            }
        }
        if agenda.upcoming.isEmpty {
            Text("Aucun événement à venir").foregroundStyle(Theme.secondary)
        } else {
            group("À venir") {
                ForEach(Array(agenda.upcoming.enumerated()), id: \.offset) { row($1, Format.when($1)) }
            }
        }
    }

    private func group(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.drawerDetail.weight(.semibold)).foregroundStyle(Theme.secondary).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    @ViewBuilder
    private func row(_ event: AgendaEvent, _ detail: String) -> some View {
        let title = event.title.isEmpty ? String(localized: "(sans titre)") : event.title
        LinkRow(title: title, detail: detail, hint: String(localized: "Ouvre l’événement dans Google Agenda"), url: event.link, open: open)
        if let meeting = event.meeting {
            let host = GoogleLinks.isGoogle(meeting) ? nil : meeting.host()
            HStack(spacing: 6) {
                DrawerButton(title: "Rejoindre") {
                    open(meeting)
                    onJoin(event)
                }
                    .font(Theme.drawerDetail)
                    .linkHover()
                    .accessibilityLabel(host.map { String(localized: "Rejoindre la visio : \(title), sur \($0)") }
                                        ?? String(localized: "Rejoindre la visio : \(title)"))
                // Tronqué au début : la fin d'un nom de domaine dit à qui il appartient.
                if let host {
                    Text(host).font(Theme.drawerDetail).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.head)
                        .accessibilityHidden(true)
                }
            }
            .padding(.bottom, 4)
        }
    }
}

/// Ligne de deux textes qui ouvre une page. Sans adresse sûre, elle reste un simple texte.
struct LinkRow: View {
    let title: String
    let detail: String
    var trailing: String?
    let hint: String
    let url: URL?
    let open: (URL) -> Void

    var body: some View {
        if let url {
            Button { open(url) } label: { content }
                .buttonStyle(HoverRowStyle())
                .help(title)
                .accessibilityLabel(label)
                .accessibilityHint(hint)
                .accessibilityAddTraits(.isLink)
        } else {
            content.padding(.vertical, HoverRowStyle.inset).accessibilityElement().accessibilityLabel(label)
        }
    }

    private var label: String { [title, detail, trailing].compactMap(\.self).joined(separator: ", ") }

    private var content: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).lineLimit(1)
            HStack(spacing: 6) {
                Text(detail).lineLimit(1)
                Spacer(minLength: 0)
                if let trailing { Text(trailing).fixedSize() }
            }
            .font(Theme.drawerDetail)
            .foregroundStyle(Theme.secondary)
        }
    }
}

struct HoverRowStyle: ButtonStyle {
    static let inset: CGFloat = 3

    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .padding(.vertical, HoverRowStyle.inset)
                .contentShape(.rect)
                .background {
                    if isHovered || configuration.isPressed {
                        RoundedRectangle(cornerRadius: 7).fill(Theme.track)
                            .strokeBorder(Theme.chipRim, lineWidth: configuration.isPressed ? 1.5 : 0.5)
                            .padding(.horizontal, -6)
                    }
                }
                .linkHover { isHovered = $0 }
        }
    }
}

private struct ServiceLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "arrow.up.right").imageScale(.small)
            }
            .font(Theme.drawerDetail)
            .frame(height: 18)
        }
        .buttonStyle(HoverRowStyle())
        .padding(.trailing, 6)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isLink)
    }
}
