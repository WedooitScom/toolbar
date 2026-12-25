import CryptoKit
import Foundation

enum LastFMError: Error, Equatable {
    case network
    /// Service indisponible, erreur passagère ou limite de débit.
    case temporary(Int)
    /// L'utilisateur n'a pas encore autorisé l'app dans le navigateur.
    case notAuthorizedYet
    case tokenExpired
    case invalidSession
    /// Clé ou secret refusé.
    case invalidKey
    case rejected(Int)
    case unreadable
    case keychain(OSStatus)

    init(code: Int) {
        self = switch code {
        case 8, 11, 16, 29: .temporary(code)
        case 14: .notAuthorizedYet
        case 15: .tokenExpired
        case 4, 9: .invalidSession
        case 10, 13, 26: .invalidKey
        default: .rejected(code)
        }
    }

    /// La même demande peut réussir plus tard.
    var isRetryable: Bool {
        switch self {
        case .network, .temporary, .unreadable: true
        default: false
        }
    }

    var message: String {
        switch self {
        case .network: String(localized: "Last.fm injoignable. Nouvel essai automatique.")
        case .temporary: String(localized: "Last.fm est momentanément indisponible. Nouvel essai automatique.")
        case .notAuthorizedYet: String(localized: "Autorisation en attente dans le navigateur.")
        case .tokenExpired: String(localized: "Délai d’autorisation dépassé. Réessayez.")
        case .invalidSession: String(localized: "Session Last.fm expirée. Reconnectez-vous.")
        case .invalidKey: String(localized: "Clé API ou secret refusé par Last.fm.")
        case .rejected(let code): String(localized: "Demande refusée par Last.fm (erreur \(code)).")
        case .unreadable: String(localized: "Réponse de Last.fm illisible.")
        case .keychain(let status): String(localized: "Trousseau inaccessible (\(status)).")
        }
    }
}

struct LastFMCredentials: Codable, Equatable, Sendable {
    var key: String
    var secret: String
    var session: String?
    var user: String?
}

struct LastFMClient: Sendable {
    static let endpoint = URL(string: "https://ws.audioscrobbler.com/2.0/")!
    static let batchSize = 50

    var send: HTTPSend = HTTP.send

    func token(_ credentials: LastFMCredentials) async throws(LastFMError) -> String {
        guard let token = try await call("auth.getToken", [:], credentials)["token"]?.string else { throw .unreadable }
        return token
    }

    static func authorizationURL(key: String, token: String) -> URL {
        URL(string: "https://www.last.fm/api/auth/?" + HTTP.query([("api_key", key), ("token", token)]))!
    }

    func session(token: String, _ credentials: LastFMCredentials) async throws(LastFMError) -> (key: String, user: String) {
        let session = try await call("auth.getSession", ["token": token], credentials)["session"]
        guard let key = session?["key"]?.string, let user = session?["name"]?.string else { throw .unreadable }
        return (key, user)
    }

    func updateNowPlaying(_ track: Track, _ credentials: LastFMCredentials) async throws(LastFMError) {
        var fields = ["artist": track.artist, "track": track.title]
        fields["album"] = track.album
        fields["duration"] = track.duration.map { String(Int($0)) }
        _ = try await call("track.updateNowPlaying", fields, credentials)
    }

    /// Au plus `batchSize` écoutes. Celles que Last.fm ignore sont traitées : les renvoyer ne changerait rien.
    func scrobble(_ scrobbles: [Scrobble], _ credentials: LastFMCredentials) async throws(LastFMError) {
        var fields: [String: String] = [:]
        for (index, scrobble) in scrobbles.prefix(Self.batchSize).enumerated() {
            fields["artist[\(index)]"] = scrobble.artist
            fields["track[\(index)]"] = scrobble.title
            fields["timestamp[\(index)]"] = String(scrobble.timestamp)
            fields["album[\(index)]"] = scrobble.album
            fields["duration[\(index)]"] = scrobble.duration.map(String.init)
        }
        guard try await call("track.scrobble", fields, credentials)["scrobbles"] != nil else { throw .unreadable }
    }

    /// MD5 des paramètres triés puis du secret, imposé par Last.fm. `format` n'est pas signé.
    static func signature(_ fields: [String: String], secret: String) -> String {
        let text = fields.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }.map { $0.key + $0.value }.joined() + secret
        return Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func call(_ method: String, _ fields: [String: String], _ credentials: LastFMCredentials) async throws(LastFMError) -> JSONValue {
        var fields = fields
        fields["method"] = method
        fields["api_key"] = credentials.key
        if !method.hasPrefix("auth.") { fields["sk"] = credentials.session }
        fields["api_sig"] = Self.signature(fields, secret: credentials.secret)
        fields["format"] = "json"
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(HTTP.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = Data(fields.sorted { $0.key < $1.key }.map { "\(HTTP.escape($0.key))=\(HTTP.escape($0.value))" }
            .joined(separator: "&").utf8)
        let data: Data, response: URLResponse
        do { (data, response) = try await send(request) } catch { throw .network }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let value = try? JSONDecoder().decode(JSONValue.self, from: data)
        // Une erreur peut arriver avec le statut 200.
        if let code = value?["error"]?.int { throw LastFMError(code: code) }
        if status == 429 || status >= 500 { throw .temporary(status) }
        guard status == 200, let value else { throw status == 200 ? .unreadable : .rejected(status) }
        return value
    }
}
