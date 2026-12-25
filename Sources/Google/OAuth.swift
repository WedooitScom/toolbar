import CryptoKit
import Foundation

struct PKCE: Sendable {
    let verifier: String

    init(verifier: String = randomToken()) {
        self.verifier = verifier
    }

    /// Méthode S256 (RFC 7636, section 4.2).
    var challenge: String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
    }
}

/// 32 octets aléatoires, soit 43 caractères base64url.
func randomToken() -> String {
    var generator = SystemRandomNumberGenerator()
    return Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URLEncoded
}

extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

enum GoogleOAuth {
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    static let revokeURL = URL(string: "https://oauth2.googleapis.com/revoke")!

    /// En-têtes et compteurs, sans le corps des messages.
    static let gmailScope = "https://www.googleapis.com/auth/gmail.metadata"
    static let calendarScope = "https://www.googleapis.com/auth/calendar.events.readonly"

    static func authorizationURL(clientID: String, redirectURI: String, state: String, pkce: PKCE) -> URL {
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "\(gmailScope) \(calendarScope)"),
            .init(name: "code_challenge", value: pkce.challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
            // Garantit un nouveau refresh token lors d'une reconnexion.
            .init(name: "prompt", value: "consent"),
        ]
        return components.url!
    }

    static func formBody(_ fields: [(String, String)]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed)! }
        return Data(fields.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&").utf8)
    }
}

/// Résultat de la redirection du navigateur vers l'adresse de loopback.
enum OAuthCallback: Equatable, Sendable {
    case code(String)
    case failure(GoogleError)
    /// Requête étrangère (favicon, `state` inconnu) : on continue d'attendre la bonne.
    case ignored

    static func parse(target: String, expectedState: String) -> Self {
        guard let components = URLComponents(string: target), components.path == "/" else { return .ignored }
        func value(_ name: String) -> String? {
            let matches = (components.queryItems ?? []).filter { $0.name == name }
            return matches.count == 1 ? matches[0].value : nil
        }
        guard value("state") == expectedState else { return .ignored }
        if let error = value("error") {
            return .failure(error == "access_denied" ? .accessDenied : .server(status: 400, message: error))
        }
        guard let code = value("code"), !code.isEmpty else { return .ignored }
        return .code(code)
    }
}
