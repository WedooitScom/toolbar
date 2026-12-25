import Foundation

/// Limites d'abonnement Claude, telles qu'affichées par la commande `/usage` de Claude Code.
struct SubscriptionLimits: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        /// Pourcentage utilisé, de 0 à 100.
        var used: Double
        /// nil si absent ou illisible.
        var resetsAt: Date?
    }

    struct ModelWindow: Equatable, Sendable {
        var name: String
        var window: Window
    }

    var session: Window?
    var week: Window?
    /// Limites hebdomadaires propres à un modèle, selon l'abonnement.
    var models: [ModelWindow] = []
    var readAt: Date

    /// Après la réinitialisation, l'ancien pourcentage est faux : il disparaît.
    /// Sans heure connue, il ne vaut que quelques minutes.
    func current(at now: Date) -> Self {
        func valid(_ window: Window) -> Bool {
            window.resetsAt.map { $0 > now } ?? (now.timeIntervalSince(readAt) < 15 * 60)
        }
        var result = self
        if let session, !valid(session) { result.session = nil }
        if let week, !valid(week) { result.week = nil }
        result.models.removeAll { !valid($0.window) }
        return result
    }

    var isEmpty: Bool { session == nil && week == nil && models.isEmpty }

    func isStale(at now: Date) -> Bool { now.timeIntervalSince(readAt) > 10 * 60 }
}

extension SubscriptionLimits {
    /// nil si aucune limite n'est reconnue. Une ligne inconnue est ignorée, jamais interprétée.
    init?(usageText: String, now: Date, timeZone: TimeZone = .current) {
        self.init(readAt: now)
        let line = /Current (session|week)(?: \(([^)]+)\))?: (\d{1,3}(?:\.\d+)?)% used(?: · resets (.+))?/
        for text in usageText.split(whereSeparator: \.isNewline) {
            guard let match = try? line.wholeMatch(in: text.trimmingCharacters(in: .whitespaces)),
                  let used = Double(match.3), used <= 100 else { continue }
            let window = Window(used: used, resetsAt: match.4.flatMap {
                Self.resetDate(String($0), now: now, timeZone: timeZone)
            })
            switch (match.1, match.2) {
            case ("session", nil): session = window
            case ("week", nil), ("week", "all models"): week = window
            case ("week", let name?): models.append(ModelWindow(name: String(name), window: window))
            default: continue
            }
        }
        if isEmpty { return nil }
    }

    /// « Dec 19 at 11:40pm (Europe/Brussels) », « Dec 21 at 9pm », « 11:40pm ».
    static func resetDate(_ text: String, now: Date, timeZone: TimeZone) -> Date? {
        let pattern = /(?:([A-Z][a-z]{2}) (\d{1,2})(?:, (\d{4}))?(?: at |, ))?(\d{1,2})(?::(\d{2}))? ?(am|pm)(?: \(([^)]+)\))?/
        guard let match = try? pattern.wholeMatch(in: text.trimmingCharacters(in: .whitespaces)),
              let hour = Int(match.4), (1...12).contains(hour) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        if let name = match.7 {
            guard let zone = TimeZone(identifier: String(name)) else { return nil }
            calendar.timeZone = zone
        } else {
            calendar.timeZone = timeZone
        }
        var parts = DateComponents(hour: hour % 12 + (match.6 == "pm" ? 12 : 0), minute: match.5.flatMap { Int($0) } ?? 0)
        guard let minute = parts.minute, minute < 60 else { return nil }

        guard let monthName = match.1 else {
            // Heure seule : sa prochaine occurrence.
            return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
        }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard let month = months.firstIndex(of: String(monthName)), let day = match.2.flatMap({ Int($0) }) else { return nil }
        (parts.month, parts.day) = (month + 1, day)
        // L'année n'est pas écrite : la plus proche de maintenant, pour passer le 31 décembre.
        let thisYear = calendar.component(.year, from: now)
        let years = match.3.flatMap { Int($0) }.map { [$0] } ?? [thisYear - 1, thisYear, thisYear + 1]
        return years.compactMap { year -> Date? in
            parts.year = year
            guard let date = calendar.date(from: parts), calendar.component(.day, from: date) == day else { return nil }
            return date
        }.min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
    }
}

/// Dernier relevé et dernier échec : un échec n'efface pas un relevé encore valable.
struct LimitsState: Equatable, Sendable {
    var limits: SubscriptionLimits?
    var failure: String?
    var isLoading = true
}
