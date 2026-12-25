import Foundation

/// Adresses ouvertes dans le navigateur. Elles ciblent le compte connecté : sans cela, Google ouvrirait le compte
/// par défaut du navigateur. Un identifiant ou une adresse douteux ne donne aucun lien.
struct GoogleLinks: Sendable {
    let account: String

    /// nil si l'adresse du compte est inconnue ou inattendue.
    init?(account: String?) {
        guard let account, account.wholeMatch(of: /[^\s@<>"]+@[^\s@<>"]+/) != nil else { return nil }
        self.account = account
    }

    var inbox: URL? { targeted(URL(string: "https://mail.google.com/mail/")!) }
    var agenda: URL? { targeted(URL(string: "https://calendar.google.com/calendar/r")!) }

    /// « Tous les messages » : la conversation reste trouvable si elle a quitté la boîte de réception.
    func conversation(_ threadID: String?) -> URL? {
        guard let threadID, threadID.wholeMatch(of: /[0-9a-f]{1,32}/) != nil else { return nil }
        return targeted(URL(string: "https://mail.google.com/mail/")!, fragment: "all/" + threadID)
    }

    func event(_ htmlLink: String?) -> URL? {
        guard let url = Self.secure(htmlLink), Self.isGoogle(url) else { return nil }
        return targeted(url)
    }

    private func targeted(_ url: URL, fragment: String? = nil) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let others = (components.percentEncodedQuery ?? "").split(separator: "&").filter { !$0.hasPrefix("authuser=") }
        components.percentEncodedQuery = (others.map(String.init) + [HTTP.query([("authuser", account)])]).joined(separator: "&")
        if let fragment { components.fragment = fragment }
        return components.url
    }

    /// Visio de l'événement. Elle s'ouvre même si le compte est inconnu.
    static func meeting(_ candidates: [String?], links: Self?) -> URL? {
        guard let url = candidates.lazy.compactMap(secure).first else { return nil }
        return isGoogle(url) ? links?.targeted(url) ?? url : url
    }

    static func isGoogle(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return host == "google.com" || host.hasSuffix(".google.com")
    }

    /// HTTPS seulement, sans identifiants ni port, qui servent à déguiser une adresse.
    static func secure(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), isSecure(url) else { return nil }
        return url
    }

    static func isSecure(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host()?.isEmpty == false && url.user() == nil && url.password() == nil && url.port == nil
    }
}
