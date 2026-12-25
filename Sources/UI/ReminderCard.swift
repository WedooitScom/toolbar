import SwiftUI

/// Rappel avant réunion, en tête du volet Calendrier.
struct ReminderCard: View {
    let reminder: MeetingReminder
    let model: TabModel
    let open: (URL) -> Void

    private var title: String { reminder.event.title.isEmpty ? String(localized: "(sans titre)") : reminder.event.title }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                // L'entrée de la minuterie tombe en début de minute : l'heure réelle donne le bon décompte.
                TimelineView(.everyMinute) { _ in
                    Text(Self.countdown(to: reminder.event.start, now: .now))
                        .font(Theme.drawerDetail.weight(.semibold)).foregroundStyle(Theme.secondary)
                }
                Text(title).font(Theme.drawerTitle).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("\(Format.time(reminder.event.start)) – \(Format.time(reminder.event.end))")
                    .font(Theme.drawerDetail).foregroundStyle(Theme.secondary)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                if let meeting = reminder.event.meeting {
                    Button {
                        open(meeting)
                        model.endReminder(reminder.key)
                    } label: {
                        Label("Rejoindre", systemImage: "video.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.onSelection)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background { Capsule().fill(Theme.selection) }
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .linkHover()
                    .accessibilityLabel("Rejoindre la visio : \(title)")
                }
                DrawerButton(title: "Ignorer") { model.endReminder(reminder.key) }
                    .accessibilityLabel("Ignorer le rappel")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: 14).fill(Theme.chip).strokeBorder(Theme.chipRim, lineWidth: 0.5) }
        .padding(.bottom, 4)
    }

    static func countdown(to start: Date, now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        switch minutes {
        case 1...: return String(localized: "Dans \(minutes) min")
        case 0: return String(localized: "Commence maintenant")
        default: return String(localized: "Commencé depuis \(-minutes) min")
        }
    }
}
