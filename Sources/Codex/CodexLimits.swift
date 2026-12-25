import Foundation

/// Limites d'utilisation de Codex (forfait ChatGPT), telles que Codex CLI les a reçues à son dernier échange.
/// Elles ne changent que lorsque Codex est utilisé : `readAt` dit de quand elles datent.
struct CodexLimits: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        /// Pourcentage utilisé, de 0 à 100.
        var used: Double
        /// Durée de la fenêtre, donnée par Codex (300 : 5 heures, 10080 : 7 jours).
        var minutes: Int
        var resetsAt: Date?

        /// Après l'heure de réinitialisation, l'ancien pourcentage est faux. Sans heure, il ne vaut que quelques minutes.
        func isCurrent(at now: Date, readAt: Date) -> Bool {
            resetsAt.map { $0 > now } ?? (now.timeIntervalSince(readAt) < 15 * 60)
        }

        /// « 5 heures », « 7 jours », « 90 min ».
        var name: String { Self.name(minutes: minutes) }

        static func name(minutes: Int) -> String {
            if minutes >= 1440, minutes % 1440 == 0 {
                let days = minutes / 1440
                return days == 1 ? String(localized: "1 jour") : String(localized: "\(days) jours")
            }
            if minutes >= 60, minutes % 60 == 0 {
                let hours = minutes / 60
                return hours == 1 ? String(localized: "1 heure") : String(localized: "\(hours) heures")
            }
            return String(localized: "\(minutes) min")
        }
    }

    /// De la plus courte à la plus longue.
    var windows: [Window]
    /// `plan_type` de Codex : « plus », « pro »…
    var plan: String?
    /// Heure de l'événement de Codex qui portait ces limites.
    var readAt: Date

    /// Fenêtre de la pastille : la plus courte, si son pourcentage vaut encore.
    func gauge(at now: Date) -> Window? {
        windows.first.flatMap { $0.isCurrent(at: now, readAt: readAt) ? $0 : nil }
    }

    /// Nom lisible du forfait.
    var planName: String? {
        guard let plan, !plan.isEmpty else { return nil }
        return switch plan.lowercased() {
        case "free": String(localized: "gratuit")
        case "plus": "Plus"
        case "pro": "Pro"
        case "prolite": "Pro Lite"
        case "team": "Team"
        case "business": "Business"
        case "enterprise": "Enterprise"
        case "edu": "Edu"
        default: plan.capitalized
        }
    }
}

/// Ce que la languette montre de Codex.
struct CodexSnapshot: Equatable, Sendable {
    /// Le dossier `~/.codex/sessions` existe.
    var hasFolder = false
    var limits: CodexLimits?
    var usage = UsageSnapshot()
    /// Dernier événement de tokens lu, toutes sessions confondues.
    var lastActivity: Date?
}
