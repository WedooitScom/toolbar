import Foundation

/// Alertes de limite d'abonnement : une au seuil, une seule fois par fenêtre, puis une à la réinitialisation.
/// La fenêtre est reconnue à son heure de réinitialisation, lue à la minute près.
/// Claude : limites 5 h et 7 jours. Codex : sa fenêtre la plus courte (moins d'un jour) et la plus longue.
@MainActor
final class LimitAlerts {
    enum Kind: String, CaseIterable, Sendable {
        case session, week, codexSession, codexWeek

        static let claude: [Self] = [.session, .week]
        static let codex: [Self] = [.codexSession, .codexWeek]

        var isCodex: Bool { Self.codex.contains(self) }

        fileprivate var resetID: String { "limit-reset-\(rawValue)" }
        fileprivate var thresholdID: String { "limit-threshold-\(rawValue)" }
        fileprivate var stateKey: String { "limitAlert.\(rawValue).window" }
        var enabledKey: String { "limitAlert.\(rawValue).enabled" }
        /// 5 h activée (mais sans effet tant que les notifications ne sont pas autorisées), 7 j désactivée.
        var enabledByDefault: Bool { self == .session || self == .codexSession }
    }

    static let thresholdKey = "limitAlert.threshold"
    static let defaultThreshold = 80
    static let thresholds = 50...95
    /// Deux heures de réinitialisation plus proches que ceci désignent la même fenêtre.
    static let sameWindowTolerance: TimeInterval = 5 * 60
    /// Au-dessus, les limites sont relues plus souvent.
    static let nearThreshold = 70.0
    static let normalInterval: TimeInterval = 5 * 60
    static let nearInterval: TimeInterval = 2 * 60

    private let notifier: any Notifier
    private let defaults: UserDefaults
    private let calendar: Calendar

    init(notifier: any Notifier, defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        (self.notifier, self.defaults, self.calendar) = (notifier, defaults, calendar)
    }

    func isEnabled(_ kind: Kind) -> Bool { defaults.object(forKey: kind.enabledKey) as? Bool ?? kind.enabledByDefault }

    var threshold: Int { Self.threshold(in: defaults) }

    static func threshold(in defaults: UserDefaults) -> Int {
        let value = defaults.object(forKey: thresholdKey) as? Int ?? defaultThreshold
        return min(max(value, thresholds.lowerBound), thresholds.upperBound)
    }

    /// Délai de relecture automatique des limites.
    static func refreshInterval(for limits: SubscriptionLimits?) -> TimeInterval {
        let used = [limits?.session?.used, limits?.week?.used].compactMap(\.self).max() ?? 0
        return used > nearThreshold ? nearInterval : normalInterval
    }

    /// Fenêtre de l'alerte déjà envoyée, si elle n'a pas encore été confirmée réinitialisée.
    func alertedWindow(_ kind: Kind) -> Date? {
        (defaults.object(forKey: kind.stateKey) as? Double).map(Date.init(timeIntervalSince1970:))
    }

    /// À chaque lecture des limites. `isAuthorized` : notifications permises par macOS.
    func update(_ limits: SubscriptionLimits?, isAuthorized: Bool, now: Date = .now) {
        update(.session, window: limits?.session.map { ($0.used, $0.resetsAt) }, name: String(localized: "5 h"),
               isAuthorized: isAuthorized && isEnabled(.session), now: now)
        update(.week, window: limits?.week.map { ($0.used, $0.resetsAt) }, name: String(localized: "7 jours"),
               isAuthorized: isAuthorized && isEnabled(.week), now: now)
    }

    /// À chaque lecture des journaux de Codex. Les limites peuvent dater du dernier usage de Codex.
    func update(codex limits: CodexLimits?, isAuthorized: Bool, now: Date = .now) {
        let windows = limits?.windows ?? []
        for kind in Kind.codex {
            let window = kind == .codexSession ? windows.first { $0.minutes < 1440 } : windows.last { $0.minutes >= 1440 }
            update(kind, window: window.map { ($0.used, $0.resetsAt) }, name: window?.name ?? "",
                   isAuthorized: isAuthorized && isEnabled(kind), now: now)
        }
    }

    /// Désactivée : plus de réinitialisation annoncée pour la fenêtre en cours.
    func disable(_ kind: Kind) {
        notifier.cancel(ids: [kind.resetID])
        defaults.removeObject(forKey: kind.stateKey)
    }

    private func update(_ kind: Kind, window: (used: Double, resetsAt: Date?)?, name: String, isAuthorized: Bool, now: Date) {
        // Sans heure de réinitialisation, la fenêtre est inconnue : rien n'est décidé.
        guard let window, let resetsAt = window.resetsAt else { return }
        let target: NotificationTarget = kind.isCodex ? .codex : .claude
        if let alerted = alertedWindow(kind), !Self.same(alerted, resetsAt) {
            if alerted > now {
                // Fenêtre changée avant l'heure prévue : la notification programmée serait fausse.
                notifier.cancel(ids: [kind.resetID])
                if isAuthorized, window.used < Double(threshold) {
                    notifier.post(id: kind.resetID, title: Self.resetTitle(kind, name),
                                  body: String(localized: "Utilisation actuelle : \(Int(window.used)) %."), target: target, at: nil)
                }
            }
            // Sinon, la notification programmée a été montrée à l'heure : la nouvelle fenêtre le confirme.
            defaults.removeObject(forKey: kind.stateKey)
        }
        guard isAuthorized, window.used >= Double(threshold), alertedWindow(kind) == nil, resetsAt > now else { return }
        let today = calendar.isDate(resetsAt, inSameDayAs: now)
        let time = resetsAt.formatted(Date.FormatStyle(date: today ? .omitted : .abbreviated, time: .shortened).locale(Format.locale))
        let used = Int(window.used)
        notifier.post(id: kind.thresholdID,
                      title: kind.isCodex ? String(localized: "Limite \(name) de Codex : \(used) % utilisés")
                                          : String(localized: "Limite \(name) de Claude : \(used) % utilisés"),
                      body: today ? String(localized: "Réinitialisation à \(time).") : String(localized: "Réinitialisation le \(time)."),
                      target: target, at: nil)
        notifier.post(id: kind.resetID, title: Self.resetTitle(kind, name),
                      body: kind.isCodex ? String(localized: "Vous pouvez de nouveau utiliser Codex.")
                                         : String(localized: "Vous pouvez de nouveau utiliser Claude."),
                      target: target, at: resetsAt)
        defaults.set(resetsAt.timeIntervalSince1970, forKey: kind.stateKey)
    }

    private static func resetTitle(_ kind: Kind, _ name: String) -> String {
        kind.isCodex ? String(localized: "Limite \(name) de Codex réinitialisée") : String(localized: "Limite \(name) de Claude réinitialisée")
    }

    static func same(_ first: Date, _ second: Date) -> Bool { abs(first.timeIntervalSince(second)) < sameWindowTolerance }
}
