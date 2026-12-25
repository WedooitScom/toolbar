import Foundation

enum ModelTint: Equatable, Sendable {
    case violet, coral, green, amber, gray
}

/// Tokens d'un modèle (ou du groupe « Autres ») et sa part dans la période. Une part, pas un quota.
struct ModelShare: Equatable, Sendable, Identifiable {
    var name: String
    var counts: TokenCounts
    /// Part des tokens entrée + sortie de la période, entre 0 et 1. nil si le total est nul.
    var share: Double?
    var tint: ModelTint
    var id: String { name }

    static let mainModelCount = 3

    /// Les principaux modèles, puis « Autres » s'il en reste.
    static func list(_ report: UsageReport) -> [Self] {
        let total = report.total.main
        func share(_ counts: TokenCounts) -> Double? { total > 0 ? Double(counts.main) / Double(total) : nil }

        // `models` est déjà trié par tokens décroissants.
        let main = report.models.prefix(mainModelCount)
        let rest = report.models.dropFirst(mainModelCount)
        var shares = zip(main, tints(for: main.map(\.name))).map { model, tint in
            Self(name: model.name, counts: model.counts, share: share(model.counts), tint: tint)
        }
        if !rest.isEmpty {
            let counts = rest.reduce(TokenCounts()) { $0 + $1.counts }
            shares.append(Self(name: String(localized: "Autres"), counts: counts, share: share(counts), tint: .gray))
        }
        return shares
    }

    /// Chaque famille garde sa couleur ; deux modèles affichés ensemble n'ont jamais la même.
    static func tints(for names: [String]) -> [ModelTint] {
        var free: [ModelTint] = [.violet, .coral, .green, .amber]
        return names.map { name in
            let preferred: ModelTint = switch name.split(separator: " ").first {
            case "Opus": .violet
            case "Sonnet": .coral
            case "Haiku": .green
            default: .amber
            }
            guard let tint = free.contains(preferred) ? preferred : free.first else { return .gray }
            free.removeAll { $0 == tint }
            return tint
        }
    }
}
