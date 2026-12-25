import Foundation
import Testing
@testable import ToolbarKit

private final class MemoryLastFMStore: LastFMStore, @unchecked Sendable {
    var value: LastFMCredentials?
    init(_ value: LastFMCredentials?) { self.value = value }
    func load() throws(LastFMError) -> LastFMCredentials? { value }
    func save(_ credentials: LastFMCredentials?) throws(LastFMError) { value = credentials }
}

/// Service simulé : répond dans l'ordre, puis toujours la dernière réponse. Aucun envoi réel.
private func service(_ replies: [String], _ requests: Requests) -> HTTPSend {
    { request in
        requests.add(request)
        let body = replies[min(requests.all.count, replies.count) - 1]
        if body == "hors ligne" { throw URLError(.notConnectedToInternet) }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor
struct LastFMTests {
    nonisolated static let credentials = LastFMCredentials(key: "cle-fictive", secret: "secret-fictif", session: "session-fictive", user: "fictif")
    nonisolated static let accepted = #"{"scrobbles":{"@attr":{"accepted":1,"ignored":0}}}"#

    static func model(credentials: LastFMCredentials? = credentials, queue: URL? = nil,
                      send: @escaping HTTPSend = service(["{}"], Requests())) -> LastFMModel {
        LastFMModel(client: LastFMClient(send: send), store: MemoryLastFMStore(credentials),
                    queue: ScrobbleQueue(url: queue ?? temporaryFile(), now: Date(timeIntervalSince1970: 1_800_000_000)), defaults: MemoryDefaults(),
                    delays: .init(authorizationPoll: .milliseconds(5), authorizationLimit: 5, retries: [.milliseconds(10)]))
    }

    static func temporaryFile() -> URL { .temporaryDirectory.appending(path: "toolbar-tests-\(UUID().uuidString).json") }

    nonisolated static func fields(_ request: URLRequest) -> [String: String] {
        var components = URLComponents()
        components.percentEncodedQuery = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        return Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
    }

    nonisolated static func method(_ request: URLRequest) -> String { fields(request)["method"] ?? "" }

    private func scrobble(_ title: String, at offset: Int = 0, duration: Int? = 200) -> Scrobble {
        Scrobble(artist: "Artiste", title: title, timestamp: 1_800_000_000 + offset, duration: duration)
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }

    @Test func requestIsSignedWithoutFormat() async throws {
        let requests = Requests()
        let client = LastFMClient(send: service([Self.accepted], requests))
        try await client.scrobble([scrobble("Été & co")], Self.credentials)
        let request = try #require(requests.all.first)
        #expect(request.httpMethod == "POST" && request.url == LastFMClient.endpoint)
        var fields = Self.fields(request)
        #expect(fields["track[0]"] == "Été & co" && fields["timestamp[0]"] == "1800000000" && fields["sk"] == "session-fictive")
        #expect(fields.removeValue(forKey: "format") == "json")
        let signature = fields.removeValue(forKey: "api_sig")
        #expect(signature == LastFMClient.signature(fields, secret: "secret-fictif"))
        // md5("a1b2" + "s"), calculé avec l'outil md5 du système.
        #expect(LastFMClient.signature(["b": "2", "a": "1"], secret: "s") == "1d0396bcbc2c54e569e7af9cf9c4685e")
        #expect(!String(decoding: request.httpBody!, as: UTF8.self).contains("secret-fictif"))
    }

    @Test func errorCodes() {
        for code in [8, 11, 16, 29] { #expect(LastFMError(code: code).isRetryable) }
        #expect(LastFMError(code: 9) == .invalidSession)
        #expect(LastFMError(code: 14) == .notAuthorizedYet)
        #expect(!LastFMError(code: 6).isRetryable && !LastFMError(code: 10).isRetryable)
    }

    @Test func connectionThroughTheBrowser() async throws {
        let requests = Requests()
        let model = Self.model(credentials: nil, send: service([
            #"{"token":"jeton"}"#, #"{"error":14,"message":""}"#, #"{"session":{"name":"fictif","key":"session"}}"#], requests))
        model.configure(key: "cle", secret: "secret")
        var opened: URL?
        model.connect { opened = $0 }
        try await settle()
        #expect(opened?.absoluteString == "https://www.last.fm/api/auth/?api_key=cle&token=jeton")
        #expect(requests.all.map(Self.method) == ["auth.getToken", "auth.getSession", "auth.getSession"])
        #expect(model.credentials == LastFMCredentials(key: "cle", secret: "secret", session: "session", user: "fictif"))
        model.disconnect()
        #expect(!model.isConnected && model.credentials?.key == "cle")
    }

    @Test func offlineScrobblesWaitAndSurviveARestart() async throws {
        let file = Self.temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let offline = Self.model(queue: file, send: service(["hors ligne"], Requests()))
        offline.scrobble(scrobble("A"), on: .mac)
        offline.scrobble(scrobble("B", at: 300), on: .mac)
        try await settle()
        #expect(offline.pendingCount == 2)
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)

        let requests = Requests()
        let online = Self.model(queue: file, send: service([Self.accepted], requests))
        try await settle()
        #expect(requests.all.count == 1)
        #expect(Self.fields(requests.all[0])["track[1]"] == "B")
        #expect(online.pendingCount == 0)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func temporaryErrorIsRetried() async throws {
        let requests = Requests()
        let model = Self.model(send: service([#"{"error":29,"message":""}"#, Self.accepted], requests))
        model.scrobble(scrobble("A"), on: .mac)
        try await settle()
        #expect(requests.all.count == 2 && model.pendingCount == 0 && model.notice == nil)
    }

    @Test func invalidSessionKeepsScrobblesAndStopsSending() async throws {
        let requests = Requests()
        let model = Self.model(send: service([#"{"error":9,"message":""}"#], requests))
        model.scrobble(scrobble("A"), on: .mac)
        try await settle()
        model.scrobble(scrobble("B", at: 300), on: .mac)
        try await settle()
        #expect(requests.all.count == 1)
        #expect(model.needsReconnection && model.pendingCount == 2)
        model.disconnect()
    }

    @Test func samePlayOnBothOutputsCountsOnce() async throws {
        let requests = Requests()
        let model = Self.model(send: service([Self.accepted], requests))
        model.scrobble(scrobble("A"), on: .mac)
        model.scrobble(scrobble("A", at: 12), on: .kef)
        model.scrobble(scrobble("A", at: 7200), on: .kef)
        try await settle()
        let sent = requests.all.flatMap { request in Self.fields(request).filter { $0.key.hasPrefix("timestamp") }.map(\.value) }
        #expect(sent.sorted() == ["1800000000", "1800007200"])
    }

    @Test func switchesStopEverything() async throws {
        let requests = Requests()
        let model = Self.model(send: service([Self.accepted], requests))
        model.sendsKef = false
        model.scrobble(scrobble("A"), on: .kef)
        model.isEnabled = false
        model.scrobble(scrobble("B"), on: .mac)
        model.nowPlaying(Track(artist: "X", title: "Y", origin: .station), on: .mac)
        try await settle()
        #expect(requests.all.isEmpty)
    }
}
