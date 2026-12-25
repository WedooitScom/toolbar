import Foundation

enum GoogleError: Error, Equatable {
    case notConfigured
    case notConnected
    case sessionExpired
    case accessDenied
    case missingPermission
    case apiDisabled
    case rateLimited
    case invalidClient
    case timedOut
    case cannotOpenBrowser
    case loopback(String)
    case network(String)
    case server(status: Int, message: String)
    case unreadableResponse
    case keychain(OSStatus)

    var message: String {
        switch self {
        case .notConfigured: "Identifiants Google non renseignés."
        case .notConnected: "Compte Google non connecté."
        case .sessionExpired: "Session Google expirée. Reconnectez-vous."
        case .accessDenied: "Accès refusé. Autorisez l’app et vérifiez que votre compte y a droit (utilisateur test)."
        case .missingPermission: "Autorisation manquante. Reconnectez-vous en cochant toutes les cases."
        case .apiDisabled: "API non activée dans votre projet Google Cloud."
        case .rateLimited: "Trop de requêtes. Nouvel essai automatique."
        case .invalidClient: "ID client ou code secret refusé par Google."
        case .timedOut: "Délai de connexion dépassé. Réessayez."
        case .cannotOpenBrowser: "Impossible d’ouvrir le navigateur."
        case .loopback(let detail): "Écoute locale impossible : \(detail)"
        case .network(let detail): "Réseau indisponible : \(detail)"
        case .server(let status, let message): "Erreur Google \(status) : \(message)"
        case .unreadableResponse: "Réponse Google illisible."
        case .keychain(let status):
            "Trousseau inaccessible : \(SecCopyErrorMessageString(status, nil) as String? ?? String(status))"
        }
    }

    /// Erreur du point de terminaison OAuth (`{"error": "...", "error_description": "..."}`).
    static func oauth(status: Int, data: Data) -> Self {
        struct Body: Decodable {
            var error: String?
            var error_description: String?
        }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        switch body?.error {
        case "invalid_grant": return .sessionExpired
        case "invalid_client", "unauthorized_client", "deleted_client": return .invalidClient
        case "access_denied": return .accessDenied
        default: return .server(status: status, message: body?.error_description ?? body?.error ?? "sans détail")
        }
    }

    /// Erreur des API Gmail et Calendar.
    static func api(status: Int, data: Data) -> Self {
        struct Body: Decodable {
            struct Content: Decodable {
                struct Reason: Decodable { var reason: String? }
                var message: String?
                var errors: [Reason]?
                var details: [Reason]?
            }
            var error: Content?
        }
        let content = (try? JSONDecoder().decode(Body.self, from: data))?.error
        let reasons = Set(((content?.errors ?? []) + (content?.details ?? [])).compactMap(\.reason))
        if !reasons.isDisjoint(with: ["accessNotConfigured", "SERVICE_DISABLED"]) { return .apiDisabled }
        if !reasons.isDisjoint(with: ["insufficientPermissions", "ACCESS_TOKEN_SCOPE_INSUFFICIENT"]) {
            return .missingPermission
        }
        if status == 429 || !reasons.isDisjoint(with: ["rateLimitExceeded", "userRateLimitExceeded"]) {
            return .rateLimited
        }
        if status == 401 { return .sessionExpired }
        return .server(status: status, message: content?.message ?? "sans détail")
    }
}
