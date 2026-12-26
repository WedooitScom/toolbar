import Foundation

enum GoogleSection<Value: Equatable & Sendable>: Equatable, Sendable {
    case notConfigured
    case disconnected
    case loading
    case loaded(Value)
    case expired
    case failed(String)

    init(error: any Error) {
        switch error as? GoogleError {
        case .notConfigured: self = .notConfigured
        case .notConnected: self = .disconnected
        case .sessionExpired: self = .expired
        case let error?: self = .failed(error.message)
        case nil: self = .failed(error.localizedDescription)
        }
    }
}

extension GoogleSection {
    var needsAttention: Bool {
        switch self {
        case .expired, .failed: true
        default: false
        }
    }
}

/// Tout ce que la languette affiche. Les vues ne connaissent que ce type, ni les logs, ni Google, ni la météo en ligne.
struct PanelState: Equatable, Sendable {
    /// nil pendant la première lecture des logs.
    var usage: UsageSnapshot?
    var limits = LimitsState()
    /// Limites et tokens de Codex CLI ; nil pendant la première lecture.
    var codex: CodexSnapshot?
    var weather = WeatherState()
    var mail: GoogleSection<MailSummary> = .loading
    var agenda: GoogleSection<AgendaSummary> = .loading
    var isRefreshing = false
    var isConnecting = false
    /// Dernier échec de connexion, d'enregistrement ou de révocation.
    var googleNotice: String?
}

struct PanelActions {
    var refresh: () -> Void = {}
    var connectGoogle: () -> Void = {}
    var cancelConnection: () -> Void = {}
    /// nil : dernier onglet affiché.
    var openSettings: (SettingsTab?) -> Void = { _ in }
    var openLink: (URL) -> Void = { _ in }
    /// Recopie un élément de l'historique dans le presse-papiers général.
    var copyClip: (UUID) -> Void = { _ in }
    /// Étagère : « Afficher dans le Finder » et « Ouvrir ».
    var revealFile: (URL) -> Void = { _ in }
    var openFile: (URL) -> Void = { _ in }
    /// « Copier tout » de la note active.
    var copyNote: () -> Void = {}
    /// Panneau d'enregistrement standard, texte brut.
    var exportNotes: () -> Void = {}
}
