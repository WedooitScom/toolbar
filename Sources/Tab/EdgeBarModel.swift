import AppKit
import Observation

/// État de la barre lumineuse : réglages, limite Claude proche, réunion imminente, musique.
/// La minuterie de la réunion dort jusqu'au prochain changement utile, sans sondage.
@MainActor @Observable
final class EdgeBarModel {
    struct Meeting: Equatable {
        var key: String
        /// Minutes restantes, 0 après le début.
        var minutes: Int
    }

    static let dismissedKey = "bar.dismissed"

    private(set) var settings: BarSettings
    /// Pourcentage de la limite Claude, s'il atteint le seuil.
    private(set) var limit: Int?
    private(set) var meeting: Meeting?
    /// Languette affichée et non masquée : sinon le disque ne tourne pas.
    var isOnScreen = false
    /// Lue par `state`, donc suivie avec lui.
    @ObservationIgnored var isMusicPlaying: () -> Bool = { false }

    /// Prochain réveil de la minuterie.
    @ObservationIgnored private(set) var wakeAt: Date?
    @ObservationIgnored private var limits: SubscriptionLimits?
    @ObservationIgnored private var events: [AgendaEvent] = []
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: () -> Date

    init(defaults: UserDefaults = .standard, clock: @escaping () -> Date = { .now }) {
        (self.defaults, self.clock) = (defaults, clock)
        settings = BarSettings(defaults: defaults)
    }

    var state: BarState { BarState(limit: limit, minutes: meeting?.minutes, hasDisc: settings.showsDisc && isMusicPlaying()) }

    var layout: BarLayout {
        let state = state
        return BarLayout(shape: settings.shape, size: settings.size, glow: settings.glow, alertItem: state.alert?.item, hasDisc: state.hasDisc)
    }

    var accessibilityLabel: String {
        [String(localized: "Déployer la languette Toolbar"),
         meeting.map { $0.minutes > 0 ? String(localized: "réunion dans \($0.minutes) min") : String(localized: "réunion commencée") },
         limit.map { String(localized: "limite Claude à \($0) %") },
         isMusicPlaying() ? String(localized: "musique en lecture") : nil].compactMap(\.self).joined(separator: ", ")
    }

    // MARK: - Sources

    /// Réglages modifiés ici ou reçus d'un autre Mac, réveil de veille, horloge et fuseau.
    func observeSystem() {
        let names: [(NotificationCenter, Notification.Name)] = [
            (.default, UserDefaults.didChangeNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
            (.default, .NSSystemClockDidChange),
            (.default, .NSSystemTimeZoneDidChange),
        ]
        observers = names.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            })
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
    }

    /// Relit les réglages et l'heure. N'assigne que ce qui change : la languette n'est redessinée que si besoin.
    func reload() {
        let settings = BarSettings(defaults: defaults)
        if settings != self.settings { self.settings = settings }
        updateLimit()
        updateMeeting()
    }

    /// À chaque lecture des limites, ou quand l'une d'elles expire.
    func update(limits: SubscriptionLimits?) {
        self.limits = limits
        updateLimit()
    }

    /// Nouvelle lecture de l'agenda principal.
    func update(events: [AgendaEvent]) {
        self.events = events
        updateMeeting()
    }

    /// « Ignorer » ou « Rejoindre » : plus de bleu pour cet événement, sauf s'il est déplacé.
    func dismiss(_ key: String) {
        let kept = ReminderPlan.recent(dismissed, now: clock())
        defaults.set(kept.union([key]).sorted(), forKey: Self.dismissedKey)
        updateMeeting()
    }

    private var dismissed: Set<String> { Set(defaults.stringArray(forKey: Self.dismissedKey) ?? []) }

    private func updateLimit() {
        let limit = settings.showsLimit ? BarState.limit(limits, threshold: LimitAlerts.threshold(in: defaults), now: clock()) : nil
        if limit != self.limit { self.limit = limit }
    }

    private func updateMeeting() {
        let now = clock()
        let plan = settings.showsMeeting
            ? ReminderPlan.schedule(events, lead: TimeInterval(settings.lead * 60), videoOnly: ReminderPlan.videoOnly(in: defaults), done: dismissed) : []
        let current = plan.filter { $0.fire <= now && $0.reminder.ends > now }.map(\.reminder)
        // Le début le plus proche, passé ou à venir ; à égalité, celui qui vient.
        let nearest = current.min {
            let (a, b) = ($0.event.start.timeIntervalSince(now), $1.event.start.timeIntervalSince(now))
            return abs(a) == abs(b) ? a > b : abs(a) < abs(b)
        }
        let meeting = nearest.map { Meeting(key: $0.key, minutes: Self.minutes(to: $0.event.start, now: now)) }
        if meeting != self.meeting { self.meeting = meeting }

        // Entrée en fenêtre, prochaine minute affichée, passage d'une réunion à l'autre, fin de fenêtre.
        var changes = plan.map(\.fire) + current.map(\.ends)
        let starts = current.map(\.event.start)
        changes += starts.filter { $0 > now }.map { $0.addingTimeInterval(-Double(Self.minutes(to: $0, now: now) - 1) * 60) }
        changes += zip(starts, starts.dropFirst()).map { $0.addingTimeInterval($1.timeIntervalSince($0) / 2) }
        schedule(changes.filter { $0 > now }.min(), now: now)
    }

    private static func minutes(to start: Date, now: Date) -> Int { max(Int((start.timeIntervalSince(now) / 60).rounded(.up)), 0) }

    private func schedule(_ date: Date?, now: Date) {
        wakeAt = date
        timer?.cancel()
        timer = nil
        guard let date else { return }
        timer = Task { [weak self] in
            // Une seule attente précise ; l'horloge peut avoir changé entre-temps, d'où le recalcul.
            guard (try? await Task.sleep(for: .seconds(max(date.timeIntervalSince(now), 0)), tolerance: .milliseconds(200))) != nil else { return }
            self?.updateMeeting()
        }
    }
}
