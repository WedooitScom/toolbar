import SwiftUI

/// Un élément de la pile : glyphe, anneau éventuel, valeur.
struct GaugeView: View {
    let item: TabItem
    let panel: PanelState
    let music: MusicModel
    var clipboard: ClipboardStore?
    var notes: NotesModel?
    var tasks: TasksModel?
    let isOpen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    if item == .music, let listening = music.active, listening.track != nil {
                        ArtistPhoto(listening: listening, diameter: Theme.ringDiameter - 6)
                        if isOpen { Circle().strokeBorder(Theme.selection, lineWidth: 2) }
                    } else {
                        GlassChip(shape: .circle, isSelected: isOpen)
                            .frame(width: Theme.discDiameter, height: Theme.discDiameter)
                        ring
                        glyph.foregroundStyle(isOpen ? Theme.onSelection : Theme.primary)
                    }
                }
                .frame(width: Theme.ringDiameter, height: Theme.ringDiameter)
                if needsAttention {
                    Image(systemName: "exclamationmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.black, Theme.warning)
                        .font(Theme.gaugeValue)
                } else {
                    Text(value).font(Theme.gaugeValue).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    /// Seule une limite est une proportion : ni les messages ni les événements n'ont d'anneau.
    @ViewBuilder
    private var ring: some View {
        if item == .claude {
            Circle().stroke(Theme.track, lineWidth: Theme.ringWidth).padding(Theme.ringWidth / 2)
            if let used = panel.limits.limits?.session?.used {
                Circle()
                    .trim(from: 0, to: used / 100)
                    .stroke(Theme.limit(used), style: StrokeStyle(lineWidth: Theme.ringWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(Theme.ringWidth / 2)
            }
        }
    }

    private var glyph: some View {
        let name = switch item {
        case .claude: "asterisk"
        case .weather: panel.weather.report?.condition.symbol ?? "cloud.sun"
        case .mail: "envelope"
        case .agenda: "calendar"
        case .music: "music.note"
        case .clipboard: clipboard?.isPaused == true ? "pause.circle" : "doc.on.clipboard"
        case .notes: "note.text"
        case .tasks: "checklist"
        }
        return Image(systemName: name).font(Theme.symbol)
    }

    private var value: String {
        switch item {
        case .claude: Format.percent(panel.limits.limits?.session.map { $0.used / 100 })
        case .weather: panel.weather.report.map { Format.temperature($0.temperature) } ?? "—"
        case .mail: googleValue(panel.mail) { Format.compact($0.unread) }
        case .agenda: googleValue(panel.agenda) { $0.next.map { Format.shortWhen($0) } ?? "—" }
        case .music: music.active == nil ? "—" : music.mac.isPlaying ? "Mac" : "KEF"
        case .clipboard: clipboard.map { $0.isPaused ? String(localized: "Pause") : $0.items.isEmpty ? "—" : Format.compact($0.items.count) } ?? "—"
        case .notes: notes.map { Format.compact($0.notes.count) } ?? "—"
        case .tasks: tasks.map { $0.open.isEmpty ? "—" : Format.compact($0.open.count) } ?? "—"
        }
    }

    private func googleValue<Value>(_ section: GoogleSection<Value>, _ text: (Value) -> String) -> String {
        switch section {
        case .loaded(let value): text(value)
        case .loading: "…"
        case .notConfigured, .disconnected: "—"
        case .expired, .failed: ""
        }
    }

    private var needsAttention: Bool {
        switch item {
        case .mail: panel.mail.needsAttention
        case .agenda: panel.agenda.needsAttention
        case .music: music.output == .kef && music.speaker.problem == .localNetworkDenied
        case .notes: notes?.failure != nil
        case .tasks: tasks?.failure != nil
        default: false
        }
    }

    private var accessibilityLabel: String {
        switch item {
        case .claude: panel.limits.limits?.session == nil ? String(localized: "Claude, limite non disponible")
                                                          : String(localized: "Claude, \(value) de la limite 5 heures utilisés")
        case .weather: panel.weather.report.map { String(localized: "Météo, \($0.condition.label), \(value)") }
            ?? String(localized: "Météo, non disponible")
        case .mail: needsAttention ? String(localized: "Gmail, action requise") : String(localized: "Gmail, non lus : \(value)")
        case .agenda: needsAttention ? String(localized: "Calendrier, action requise")
                                     : String(localized: "Calendrier, prochain événement : \(value)")
        case .music: music.active.map { active in
            let playing = [active.title, active.artist ?? active.station].compactMap(\.self).joined(separator: ", ")
            return String(localized: "Musique, \(playing), sur \(value)")
        } ?? String(localized: "Musique, rien en lecture")
        case .clipboard: clipboard?.isPaused == true ? String(localized: "Presse-papiers, en pause")
                                                     : String(localized: "Presse-papiers, \(clipboard?.items.count ?? 0) copies récentes")
        case .notes: String(localized: "Notes, \(notes?.notes.count ?? 0)")
        case .tasks: String(localized: "Tâches, \(tasks?.open.count ?? 0) à faire")
        }
    }
}
