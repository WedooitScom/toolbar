import AppKit

/// Rappel affiché : la languette reste ouverte sur le Calendrier jusqu'à « Rejoindre », « Ignorer »
/// ou quelques minutes après le début.
struct MeetingReminder: Equatable, Sendable {
    var event: AgendaEvent
    /// Identifiant et heure de début : un événement déplacé est rappelé de nouveau.
    var key: String
    var ends: Date
}

/// Choix des rappels. Sans état : les tests le vérifient avec une horloge fictive.
enum ReminderPlan {
    static let leadKey = "reminder.lead"
    static let enabledKey = "reminder.enabled"
    static let videoOnlyKey = "reminder.videoOnly"
    static let leads = [1, 2, 5, 10, 15]
    static let defaultLead = 5
    /// Le rappel reste affiché jusqu'à cette durée après le début.
    static let lingering: TimeInterval = 5 * 60

    static func key(_ event: AgendaEvent) -> String? {
        event.id.map { "\($0)|\(Int(event.start.timeIntervalSince1970))" }
    }

    static func videoOnly(in defaults: UserDefaults) -> Bool { defaults.object(forKey: videoOnlyKey) as? Bool ?? false }

    /// Les clés des événements commencés il y a plus d'un jour ne servent plus.
    static func recent(_ keys: Set<String>, now: Date) -> Set<String> {
        keys.filter { key in
            key.split(separator: "|").last.flatMap { Double($0) }.map { now.timeIntervalSince1970 - $0 < 86_400 } ?? false
        }
    }

    /// Instant du rappel de chaque événement éligible, du plus proche au plus lointain.
    static func schedule(_ events: [AgendaEvent], lead: TimeInterval, videoOnly: Bool, done: Set<String>) -> [(fire: Date, reminder: MeetingReminder)] {
        events.compactMap { event in
            guard !event.isAllDay, !videoOnly || event.meeting != nil, let key = key(event), !done.contains(key) else { return nil }
            return (event.start.addingTimeInterval(-lead), MeetingReminder(event: event, key: key, ends: event.start.addingTimeInterval(lingering)))
        }
        .sorted { $0.fire < $1.fire }
    }
}

/// Minuterie des rappels avant réunion. Elle dort jusqu'au prochain instant utile, sans sondage,
/// et se recalcule à chaque lecture de l'agenda, au réveil et au changement d'horloge ou de fuseau.
@MainActor
final class MeetingReminders {
    private static let doneKey = "reminder.done"

    /// Rappel à montrer, une seule fois par événement.
    var onShow: (MeetingReminder) -> Void = { _ in }
    /// Fin du rappel affiché : 5 min après le début, ou événement disparu de l'agenda.
    var onEnd: (MeetingReminder) -> Void = { _ in }

    private(set) var active: MeetingReminder?
    /// Prochain réveil de la minuterie.
    private(set) var wakeAt: Date?
    private var events: [AgendaEvent] = []
    private var timer: Task<Void, Never>?
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    private let defaults: UserDefaults
    private let clock: () -> Date

    init(defaults: UserDefaults = .standard, clock: @escaping () -> Date = { .now }) {
        (self.defaults, self.clock) = (defaults, clock)
    }

    var isEnabled: Bool { defaults.object(forKey: ReminderPlan.enabledKey) as? Bool ?? true }
    var lead: Int {
        let value = defaults.object(forKey: ReminderPlan.leadKey) as? Int ?? ReminderPlan.defaultLead
        return ReminderPlan.leads.contains(value) ? value : ReminderPlan.defaultLead
    }
    var videoOnly: Bool { ReminderPlan.videoOnly(in: defaults) }

    /// Rappels déjà montrés, conservés pour ne jamais rappeler deux fois le même événement.
    var done: Set<String> { Set(defaults.stringArray(forKey: Self.doneKey) ?? []) }

    /// Réveil de veille, horloge et fuseau : l'heure du prochain rappel est recalculée.
    func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        let names: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.didWakeNotification),
            (.default, .NSSystemClockDidChange),
            (.default, .NSSystemTimeZoneDidChange),
        ]
        observers = names.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reschedule() }
            })
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
    }

    /// Nouvelle lecture de l'agenda principal.
    func update(_ events: [AgendaEvent]) {
        self.events = events
        // Événement supprimé, déplacé ou décliné pendant son rappel.
        if let active, !events.contains(where: { ReminderPlan.key($0) == active.key }) { end() }
        reschedule()
    }

    /// Repli demandé par l'utilisateur.
    func dismiss(_ key: String) {
        guard active?.key == key else { return }
        active = nil
        reschedule()
    }

    /// Montre les rappels dus, termine celui qui a expiré, puis programme le prochain réveil.
    func reschedule() {
        let now = clock()
        if let active, active.ends <= now { end() }
        let plan = isEnabled ? ReminderPlan.schedule(events, lead: TimeInterval(lead * 60), videoOnly: videoOnly, done: done) : []
        // Un rappel dû est montré même en retard (réveil de veille), tant que la réunion n'est pas finie de commencer.
        // Une réunion qui suit remplace le rappel de la précédente.
        if let due = plan.last(where: { $0.fire <= now && $0.reminder.ends > now }) {
            if active != nil { end() }
            markDone(due.reminder.key, now: now)
            active = due.reminder
            onShow(due.reminder)
        }
        let nextFire = plan.first { $0.fire > now && $0.reminder.key != active?.key }?.fire
        wakeAt = [nextFire, active?.ends].compactMap(\.self).min()
        timer?.cancel()
        timer = nil
        guard let wakeAt else { return }
        let delay = wakeAt.timeIntervalSince(now)
        timer = Task { [weak self] in
            // Une seule attente précise ; l'horloge peut avoir changé entre-temps, d'où le recalcul.
            guard (try? await Task.sleep(for: .seconds(max(delay, 0)), tolerance: .milliseconds(200))) != nil else { return }
            self?.reschedule()
        }
    }

    private func end() {
        guard let active else { return }
        self.active = nil
        onEnd(active)
    }

    private func markDone(_ key: String, now: Date) {
        defaults.set(ReminderPlan.recent(done, now: now).union([key]).sorted(), forKey: Self.doneKey)
    }
}
