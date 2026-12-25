import Foundation

/// Compteurs de tokens, tels que rapportés par `message.usage`.
struct TokenCounts: Codable, Equatable, Sendable {
    var input = 0
    var output = 0
    var cacheCreation = 0
    var cacheRead = 0

    /// Chiffre principal affiché. Le cache est présenté à part : ses lectures écraseraient le reste.
    var main: Int { input + output }

    static func + (a: Self, b: Self) -> Self {
        Self(input: a.input + b.input,
             output: a.output + b.output,
             cacheCreation: a.cacheCreation + b.cacheCreation,
             cacheRead: a.cacheRead + b.cacheRead)
    }

    /// Les lignes d'une même réponse peuvent porter des valeurs partielles : la plus grande est la bonne.
    func maximum(_ other: Self) -> Self {
        Self(input: max(input, other.input),
             output: max(output, other.output),
             cacheCreation: max(cacheCreation, other.cacheCreation),
             cacheRead: max(cacheRead, other.cacheRead))
    }
}

/// Une réponse de modèle. Les identifiants sont des empreintes : rien du contenu n'est conservé.
struct UsageRecord: Codable, Equatable, Sendable {
    struct Key: Hashable {
        var message: UInt64
        var request: UInt64?
    }

    var messageKey: UInt64
    var requestKey: UInt64?
    var model: String
    /// Secondes depuis 1970 ; nil si l'horodatage est absent ou illisible.
    var timestamp: Double?
    var counts: TokenCounts

    var key: Key { Key(message: messageKey, request: requestKey) }

    mutating func merge(_ other: Self) {
        counts = counts.maximum(other.counts)
        timestamp = [timestamp, other.timestamp].compactMap { $0 }.min()
    }
}

/// Déduplique les réponses sur (message.id, requestId).
struct UsageDeduplicator {
    private(set) var records: [UsageRecord.Key: UsageRecord] = [:]

    mutating func add(_ record: UsageRecord) {
        if records[record.key]?.merge(record) == nil {
            records[record.key] = record
        }
    }

    /// Rattache les lignes sans `requestId` à la réponse de même `message.id`, si elle est unique.
    func resolved() -> [UsageRecord] {
        var result = records
        let orphans = records.values.filter { $0.requestKey == nil }
        guard !orphans.isEmpty else { return Array(result.values) }
        let keysByMessage = Dictionary(grouping: records.keys.filter { $0.request != nil }, by: \.message)
        for orphan in orphans {
            guard let keys = keysByMessage[orphan.messageKey], keys.count == 1 else { continue }
            result[keys[0]]?.merge(orphan)
            result[orphan.key] = nil
        }
        return Array(result.values)
    }
}

enum UsagePeriod: String, CaseIterable, Identifiable, Sendable {
    case today, week, month, all

    var id: Self { self }

    var title: String {
        switch self {
        case .today: String(localized: "Aujourd’hui")
        case .week: String(localized: "7 jours")
        case .month: String(localized: "30 jours")
        case .all: String(localized: "Tout")
        }
    }

    var shortTitle: String {
        switch self {
        case .today: String(localized: "Jour")
        case .week: String(localized: "7 j")
        case .month: String(localized: "30 j")
        case .all: String(localized: "Tout")
        }
    }

    /// Complète « 73 % des tokens … ».
    var scope: String {
        switch self {
        case .today: String(localized: "du jour")
        case .week: String(localized: "sur 7 jours")
        case .month: String(localized: "sur 30 jours")
        case .all: String(localized: "des logs locaux")
        }
    }

    /// Début de la période en jours calendaires locaux, jour courant inclus.
    func start(now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .today: return today
        case .week: return calendar.date(byAdding: .day, value: -6, to: today)
        case .month: return calendar.date(byAdding: .day, value: -29, to: today)
        case .all: return nil
        }
    }
}

struct ModelUsage: Identifiable, Equatable, Sendable {
    var name: String
    var counts: TokenCounts
    var id: String { name }
}

struct UsageReport: Equatable, Sendable {
    var models: [ModelUsage] = []
    var total: TokenCounts { models.reduce(TokenCounts()) { $0 + $1.counts } }
}

struct UsageSnapshot: Equatable, Sendable {
    var reports: [UsagePeriod: UsageReport] = [:]
    var fileCount = 0

    subscript(period: UsagePeriod) -> UsageReport { reports[period] ?? UsageReport() }

    static func make(records: [UsageRecord], fileCount: Int, now: Date, calendar: Calendar) -> Self {
        var snapshot = Self(fileCount: fileCount)
        for period in UsagePeriod.allCases {
            let start = period.start(now: now, calendar: calendar)?.timeIntervalSince1970
            var byModel: [String: TokenCounts] = [:]
            for record in records {
                if let start {
                    guard let timestamp = record.timestamp, timestamp >= start else { continue }
                }
                byModel[ModelName.display(record.model), default: TokenCounts()] =
                    byModel[ModelName.display(record.model), default: TokenCounts()] + record.counts
            }
            let models = byModel
                .map { ModelUsage(name: $0.key, counts: $0.value) }
                .sorted { ($0.counts.main, $1.name) > ($1.counts.main, $0.name) }
            snapshot.reports[period] = UsageReport(models: models)
        }
        return snapshot
    }
}
