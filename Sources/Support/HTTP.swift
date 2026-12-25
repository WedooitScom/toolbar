import Foundation

/// Envoi d'une requête ; remplacé par une fonction factice dans les tests.
typealias HTTPSend = @Sendable (URLRequest) async throws -> (Data, URLResponse)

enum HTTP {
    /// Générique : rien qui identifie l'utilisateur.
    static let userAgent = "Toolbar/1.0"

    /// Ni cookies ni cache sur disque.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    static let send: HTTPSend = { try await session.data(for: $0) }

    /// `+`, `&`, `\` et `%` sont toujours encodés, contrairement à `URLComponents`.
    static func query(_ items: [(String, String)]) -> String {
        items.map { "\($0)=\(escape($1))" }.joined(separator: "&")
    }

    static func escape(_ text: String, keeping extra: String = "") -> String {
        let allowed = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~" + extra
        return text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: allowed)) ?? ""
    }
}

extension UserDefaults {
    func decoded<Value: Decodable>(_ type: Value.Type, forKey key: String) -> Value? {
        data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func encode(_ value: some Encodable, forKey key: String) {
        set(try? JSONEncoder().encode(value), forKey: key)
    }
}
