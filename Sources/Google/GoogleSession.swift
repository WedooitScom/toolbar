import Foundation

/// Identifiants, connexion OAuth et requêtes autorisées. L'access token reste en mémoire.
actor GoogleSession {
    struct Status: Equatable, Sendable {
        var clientID = ""
        var isConfigured = false
        var isConnected = false
        var isExpired = false
    }

    private struct AccessToken {
        var value: String
        var expiry: Date
    }

    private struct TokenResponse: Decodable {
        var access_token: String
        var expires_in: Double?
        var refresh_token: String?
        var scope: String?
    }

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private static let signInTimeout: Duration = .seconds(180)

    private let store: any CredentialStore
    private let transport: Transport
    private var credentials: GoogleCredentials?
    private var isLoaded = false
    private var isExpired = false
    private var accessToken: AccessToken?
    /// Adresse du compte, en mémoire seulement.
    private var address: String?
    private var refreshTask: Task<AccessToken, any Error>?

    init(store: any CredentialStore = KeychainCredentialStore(), transport: Transport? = nil) {
        self.store = store
        self.transport = transport ?? Self.defaultTransport()
    }

    /// Session éphémère : ni cookies ni cache sur disque pour les réponses Gmail et Calendar.
    private static func defaultTransport() -> Transport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: configuration)
        return { try await session.data(for: $0) }
    }

    func status() throws -> Status {
        guard let credentials = try loadCredentials() else { return Status() }
        return Status(clientID: credentials.clientID, isConfigured: !credentials.clientID.isEmpty,
                      isConnected: credentials.refreshToken != nil, isExpired: isExpired)
    }

    /// Un secret vide conserve celui déjà enregistré, si l'ID client est inchangé.
    func configure(clientID: String, clientSecret: String) throws {
        let current = try loadCredentials()
        let sameClient = current?.clientID == clientID
        if sameClient, clientSecret.isEmpty { return }
        try replace(with: GoogleCredentials(clientID: clientID, clientSecret: clientSecret,
                                            refreshToken: sameClient ? current?.refreshToken : nil))
    }

    func connect(openURL: @Sendable (URL) async -> Bool) async throws {
        guard let client = try loadCredentials(), !client.clientID.isEmpty else { throw GoogleError.notConfigured }
        let pkce = PKCE()
        let state = randomToken()
        let server = try LoopbackServer(expectedState: state)
        defer { server.stop() }
        let redirectURI = "http://127.0.0.1:\(try await server.start())"

        guard await openURL(GoogleOAuth.authorizationURL(clientID: client.clientID, redirectURI: redirectURI,
                                                         state: state, pkce: pkce)) else {
            throw GoogleError.cannotOpenBrowser
        }
        let code = try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await server.waitForCode() }
            group.addTask {
                try await Task.sleep(for: Self.signInTimeout)
                throw GoogleError.timedOut
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }

        let response = try await requestToken(client, [
            ("grant_type", "authorization_code"), ("code", code),
            ("code_verifier", pkce.verifier), ("redirect_uri", redirectURI),
        ])
        try Task.checkCancellation()
        let granted = Set((response.scope ?? "").split(separator: " ").map(String.init))
        guard granted.isSuperset(of: [GoogleOAuth.gmailScope, GoogleOAuth.calendarScope]) else {
            throw GoogleError.missingPermission
        }
        guard let refreshToken = response.refresh_token else { throw GoogleError.unreadableResponse }
        var updated = client
        updated.refreshToken = refreshToken
        try replace(with: updated)
        accessToken = Self.accessToken(response)
    }

    /// Oublie la session localement, puis la révoque chez Google. Renvoie `false` si la révocation a échoué.
    func disconnect() async throws -> Bool {
        guard var updated = try loadCredentials(), let token = updated.refreshToken else { return true }
        updated.refreshToken = nil
        try replace(with: updated)
        let response = try? await post(GoogleOAuth.revokeURL, [("token", token)])
        return response?.status == 200
    }

    func get<Value: Decodable & Sendable>(_ url: URL, as type: Value.Type) async throws -> Value {
        var (data, status) = try await authorizedData(url, forceRefresh: false)
        if status == 401 { (data, status) = try await authorizedData(url, forceRefresh: true) }
        guard status == 200 else { throw GoogleError.api(status: status, data: data) }
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw GoogleError.unreadableResponse }
        return value
    }

    /// Adresse du compte connecté, autorisée par le scope gmail.metadata. Un échec ne prive que des liens.
    func account() async -> String? {
        if let address { return address }
        let token = credentials?.refreshToken
        let profile = try? await get(URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/profile?fields=emailAddress")!,
                                     as: GmailProfile.self)
        // Le compte a pu changer pendant la requête.
        guard let token, token == credentials?.refreshToken else { return nil }
        address = profile?.emailAddress
        return address
    }

    // MARK: - Jetons

    private func authorizedData(_ url: URL, forceRefresh: Bool) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        let token = try await validAccessToken(forceRefresh: forceRefresh)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await send(request)
    }

    private func validAccessToken(forceRefresh: Bool) async throws -> String {
        if !forceRefresh, let accessToken, accessToken.expiry > .now { return accessToken.value }
        // Gmail et Calendar interrogent en parallèle : un seul renouvellement à la fois.
        if let refreshTask { return try await refreshTask.value.value }

        guard let credentials = try loadCredentials() else { throw GoogleError.notConfigured }
        guard let refreshToken = credentials.refreshToken else { throw GoogleError.notConnected }
        if isExpired { throw GoogleError.sessionExpired }

        let task = Task {
            Self.accessToken(try await requestToken(credentials, [
                ("grant_type", "refresh_token"), ("refresh_token", refreshToken),
            ]))
        }
        refreshTask = task
        let result = await task.result
        // Déconnexion ou reconnexion pendant la requête : ce résultat concerne une ancienne session.
        guard refreshTask == task else { throw GoogleError.notConnected }
        refreshTask = nil
        switch result {
        case .success(let token):
            accessToken = token
            return token.value
        case .failure(let error):
            if error as? GoogleError == .sessionExpired { isExpired = true }
            throw error
        }
    }

    private static func accessToken(_ response: TokenResponse) -> AccessToken {
        AccessToken(value: response.access_token, expiry: .now.addingTimeInterval((response.expires_in ?? 3600) - 60))
    }

    private func requestToken(_ client: GoogleCredentials, _ fields: [(String, String)]) async throws -> TokenResponse {
        var fields = fields + [("client_id", client.clientID)]
        if !client.clientSecret.isEmpty { fields.append(("client_secret", client.clientSecret)) }
        let (data, status) = try await post(GoogleOAuth.tokenURL, fields)
        guard status == 200 else { throw GoogleError.oauth(status: status, data: data) }
        guard let response = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw GoogleError.unreadableResponse
        }
        return response
    }

    // MARK: - Transport

    private func post(_ url: URL, _ fields: [(String, String)]) async throws -> (data: Data, status: Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = GoogleOAuth.formBody(fields)
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        do {
            let (data, response) = try await transport(request)
            guard let http = response as? HTTPURLResponse else { throw GoogleError.unreadableResponse }
            return (data, http.statusCode)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw GoogleError.network(error.localizedDescription)
        }
    }

    // MARK: - Stockage

    /// Identifiants reçus d'un autre Mac : relus du Trousseau, la session en mémoire repart de zéro.
    func reload() {
        isLoaded = false
        credentials = nil
        accessToken = nil
        address = nil
        refreshTask = nil
        isExpired = false
    }

    private func loadCredentials() throws -> GoogleCredentials? {
        if !isLoaded {
            credentials = try store.load()
            isLoaded = true
        }
        return credentials
    }

    private func replace(with updated: GoogleCredentials) throws {
        try store.save(updated)
        credentials = updated
        accessToken = nil
        address = nil
        refreshTask = nil
        isExpired = false
    }
}
