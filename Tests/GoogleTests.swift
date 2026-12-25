import Foundation
import Testing
@testable import ToolbarKit

struct OAuthTests {
    @Test func pkceMatchesRFC7636AppendixB() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func generatedVerifierIsValid() {
        let verifier = PKCE().verifier
        #expect(verifier.count == 43)
        #expect(verifier.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) })
        #expect(verifier != PKCE().verifier)
    }

    @Test(arguments: [
        ("/?state=s&code=4%2F0Ab", OAuthCallback.code("4/0Ab")),
        ("/?state=s&error=access_denied", .failure(.accessDenied)),
        ("/?state=autre&code=x", .ignored),
        ("/?state=autre&error=access_denied", .ignored),
        ("/?code=x", .ignored),
        ("/?state=s", .ignored),
        ("/?state=s&code=", .ignored),
        ("/?state=s&state=s&code=x", .ignored),
        ("/favicon.ico", .ignored),
        ("/autre?state=s&code=x", .ignored),
    ])
    func callback(target: String, expected: OAuthCallback) {
        #expect(OAuthCallback.parse(target: target, expectedState: "s") == expected)
    }

    @Test func formBodyEscapesReservedCharacters() {
        #expect(GoogleOAuth.formBody([("code", "4/0+a b&c=é")]) == Data("code=4%2F0%2Ba%20b%26c%3D%C3%A9".utf8))
    }
}

private final class MemoryStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: GoogleCredentials?
    init(_ value: GoogleCredentials?) { self.value = value }
    func load() -> GoogleCredentials? { lock.withLock { value } }
    func save(_ credentials: GoogleCredentials) { lock.withLock { value = credentials } }
}

private actor FakeGoogle {
    private(set) var tokenRequests: [[String: String]] = []
    private let respond: @Sendable (URLRequest) -> (Int, String)

    init(_ respond: @escaping @Sendable (URLRequest) -> (Int, String)) { self.respond = respond }

    func handle(_ request: URLRequest) async throws -> (Data, URLResponse) {
        if request.url == GoogleOAuth.tokenURL {
            tokenRequests.append(query(String(decoding: request.httpBody ?? Data(), as: UTF8.self)))
            try await Task.sleep(for: .milliseconds(20))
        }
        let (status, body) = respond(request)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private func query(_ text: String) -> [String: String] {
    var components = URLComponents()
    components.percentEncodedQuery = text
    return Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
}

private let client = GoogleCredentials(clientID: "id-test", clientSecret: "secret-test")
private let connected = GoogleCredentials(clientID: "id-test", clientSecret: "secret-test", refreshToken: "r1")

struct GoogleSessionTests {
    /// Parcours complet : vrai serveur de loopback, navigateur et Google simulés.
    @Test(.timeLimit(.minutes(1))) func connectExchangesCodeAndStoresRefreshToken() async throws {
        let store = MemoryStore(client)
        let scopes = "\(GoogleOAuth.gmailScope) \(GoogleOAuth.calendarScope)"
        let google = FakeGoogle { _ in
            (200, #"{"access_token":"a1","expires_in":3600,"refresh_token":"r1","scope":"\#(scopes)"}"#)
        }
        let session = GoogleSession(store: store) { try await google.handle($0) }

        let challenge = Box<String>()
        try await session.connect { url in
            let parameters = query(url.query(percentEncoded: true) ?? "")
            challenge.value = parameters["code_challenge"]
            let redirect = parameters["redirect_uri"]!
            #expect(redirect.hasPrefix("http://127.0.0.1:"))
            // Un `state` étranger est rejeté sans interrompre l'attente.
            let forged = try? await URLSession.shared.data(from: URL(string: "\(redirect)/?state=faux&code=volé")!)
            #expect((forged?.1 as? HTTPURLResponse)?.statusCode == 404)
            Task { try? await URLSession.shared.data(from: URL(string: "\(redirect)/?state=\(parameters["state"]!)&code=c1")!) }
            return true
        }

        let request = try #require(await google.tokenRequests.first)
        #expect(request["code"] == "c1")
        #expect(request["client_secret"] == "secret-test")
        #expect(PKCE(verifier: request["code_verifier"] ?? "").challenge == challenge.value)
        #expect(store.load()?.refreshToken == "r1")
        #expect(try await session.status().isConnected)
    }

    @Test(.timeLimit(.minutes(1))) func cancellingConnectionStopsWaiting() async throws {
        let session = GoogleSession(store: MemoryStore(client)) { _ in throw URLError(.badURL) }
        let opened = AsyncStream<Void>.makeStream()
        let task = Task { try await session.connect { _ in opened.continuation.yield(); return true } }
        for await _ in opened.stream { break }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test(.timeLimit(.minutes(1))) func partialConsentIsReported() async throws {
        let store = MemoryStore(client)
        let google = FakeGoogle { _ in
            (200, #"{"access_token":"a","refresh_token":"r","scope":"\#(GoogleOAuth.gmailScope)"}"#)
        }
        let session = GoogleSession(store: store) { try await google.handle($0) }
        await #expect(throws: GoogleError.missingPermission) {
            try await session.connect { url in
                let parameters = query(url.query(percentEncoded: true) ?? "")
                let callback = "\(parameters["redirect_uri"]!)/?state=\(parameters["state"]!)&code=c"
                Task { try? await URLSession.shared.data(from: URL(string: callback)!) }
                return true
            }
        }
        #expect(store.load()?.refreshToken == nil)
    }

    @Test func parallelRequestsShareOneRefresh() async throws {
        let google = FakeGoogle { request in
            request.url == GoogleOAuth.tokenURL ? (200, #"{"access_token":"a","expires_in":3600}"#)
                                                : (200, #"{"messagesUnread":3}"#)
        }
        let session = GoogleSession(store: MemoryStore(connected)) { try await google.handle($0) }
        let url = URL(string: "https://gmail.googleapis.com/x")!
        async let first = session.get(url, as: GmailLabel.self)
        async let second = session.get(url, as: GmailLabel.self)
        #expect(try await first.messagesUnread == 3)
        #expect(try await second.messagesUnread == 3)
        #expect(await google.tokenRequests.count == 1)
    }

    @Test func revokedRefreshTokenMeansExpiredSession() async throws {
        let google = FakeGoogle { _ in (400, #"{"error":"invalid_grant","error_description":"expired"}"#) }
        let session = GoogleSession(store: MemoryStore(connected)) { try await google.handle($0) }
        await #expect(throws: GoogleError.sessionExpired) { try await GmailClient(session: session).summary() }
        await #expect(throws: GoogleError.sessionExpired) { try await GmailClient(session: session).summary() }
        #expect(try await session.status().isExpired)
        // Inutile de redemander à Google tant que l'utilisateur ne s'est pas reconnecté.
        #expect(await google.tokenRequests.count == 1)
    }

    @Test func disconnectForgetsTokenButKeepsClient() async throws {
        let store = MemoryStore(connected)
        let google = FakeGoogle { _ in (500, "") }
        let session = GoogleSession(store: store) { try await google.handle($0) }
        #expect(try await session.disconnect() == false)
        #expect(store.load() == client)
    }

    @Test func changingClientDropsItsToken() async throws {
        let store = MemoryStore(connected)
        let session = GoogleSession(store: store) { _ in throw URLError(.badURL) }
        try await session.configure(clientID: "id-test", clientSecret: "")
        #expect(store.load() == connected)
        try await session.configure(clientID: "autre", clientSecret: "s")
        #expect(store.load() == GoogleCredentials(clientID: "autre", clientSecret: "s"))
    }

    @Test func unconfiguredSession() async throws {
        let session = GoogleSession(store: MemoryStore(nil)) { _ in throw URLError(.badURL) }
        await #expect(throws: GoogleError.notConfigured) { try await GmailClient(session: session).summary() }
    }

    @Test(arguments: [
        (403, #"{"error":{"message":"m","errors":[{"reason":"accessNotConfigured"}]}}"#, GoogleError.apiDisabled),
        (403, #"{"error":{"message":"m","details":[{"reason":"SERVICE_DISABLED"},{"links":[]}]}}"#, .apiDisabled),
        (403, #"{"error":{"message":"m","errors":[{"reason":"insufficientPermissions"}]}}"#, .missingPermission),
        (403, #"{"error":{"message":"m","errors":[{"reason":"rateLimitExceeded"}]}}"#, .rateLimited),
        (429, "", .rateLimited),
        (401, "", .sessionExpired),
        (500, #"{"error":{"message":"interne"}}"#, .server(status: 500, message: "interne")),
        (502, "<html>", .server(status: 502, message: "sans détail")),
    ])
    func apiErrors(status: Int, body: String, expected: GoogleError) {
        #expect(GoogleError.api(status: status, data: Data(body.utf8)) == expected)
    }
}

private final class Box<Value>: @unchecked Sendable { var value: Value? }

struct GmailTests {
    private static func session(unread: [String], inbox: [String] = [], profile: (Int, String) = (200, #"{"emailAddress":"moi+test@example.com"}"#),
                                urls: Requests = Requests()) -> GoogleSession {
        let google = FakeGoogle { request in
            urls.add(request)
            let url = request.url!, name = url.lastPathComponent
            #expect(url.query()?.contains("q=") != true)
            func list(_ ids: [String]) -> String { "{\"messages\":[\(ids.map { "{\"id\":\"\($0)\"}" }.joined(separator: ","))]}" }
            switch name {
            case "token": return (200, #"{"access_token":"a","expires_in":3600}"#)
            case "INBOX": return (200, #"{"messagesUnread":\#(unread.count)}"#)
            case "profile": return profile
            case "messages": return (200, url.query()!.contains("labelIds=UNREAD") ? list(unread) : list(inbox))
            case "supprime": return (404, "")
            default:
                // « m3 » : reçu 3 s après 2026, conversation « a3 ».
                let number = name.dropFirst()
                return (200, #"{"threadId":"a\#(number)","internalDate":"176722560\#(number)000","payload":{"headers":[{"name":"from","value":"\"Camille Martin\" <c@example.com>"},{"name":"Subject","value":"Objet \#(number)"}]}}"#)
            }
        }
        return GoogleSession(store: MemoryStore(connected)) { try await google.handle($0) }
    }

    @Test func fiveUnreadMessagesNewestFirst() async throws {
        let urls = Requests()
        let summary = try await GmailClient(session: Self.session(unread: ["m2", "m5", "supprime", "m1", "m4"], urls: urls)).summary()
        #expect(summary.unread == 5)
        #expect(summary.messages.map(\.subject) == ["Objet 5", "Objet 4", "Objet 2", "Objet 1"])
        #expect(summary.messages[0].sender == "Camille Martin")
        #expect(summary.messages[0].date == Date(timeIntervalSince1970: 1_767_225_605))
        #expect(summary.messages[0].link?.absoluteString == "https://mail.google.com/mail/?authuser=moi%2Btest%40example.com#all/a5")
        #expect(summary.link?.absoluteString == "https://mail.google.com/mail/?authuser=moi%2Btest%40example.com")
        #expect(summary.latest == nil)
        let list = try #require(urls.all.first { $0.url!.lastPathComponent == "messages" }?.url?.query())
        #expect(list == "labelIds=INBOX&labelIds=UNREAD&maxResults=5")
        #expect(urls.all.allSatisfy { $0.httpMethod == "GET" || $0.url == GoogleOAuth.tokenURL })
    }

    @Test func latestIsShownWhenEverythingIsRead() async throws {
        let summary = try await GmailClient(session: Self.session(unread: [], inbox: ["m7"])).summary()
        #expect(summary.messages.isEmpty && summary.latest?.subject == "Objet 7" && summary.unread == 0)
    }

    @Test func emptyInbox() async throws {
        let summary = try await GmailClient(session: Self.session(unread: [])).summary()
        #expect(summary.messages.isEmpty && summary.latest == nil)
    }

    /// Plutôt aucun lien que le mauvais compte.
    @Test func unknownAccountGivesNoLink() async throws {
        let summary = try await GmailClient(session: Self.session(unread: ["m1"], profile: (500, ""))).summary()
        #expect(summary.messages.count == 1 && summary.messages[0].link == nil && summary.link == nil)
    }

    @Test func accountIsReadOnceThenForgotten() async throws {
        let urls = Requests()
        let session = Self.session(unread: [], urls: urls)
        _ = try await session.status()
        #expect(await session.account() == "moi+test@example.com")
        #expect(await session.account() == "moi+test@example.com")
        #expect(urls.all.count { $0.url!.lastPathComponent == "profile" } == 1)
        _ = try await session.disconnect()
        #expect(await session.account() == nil)
    }

    @Test func receptionDate() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        func text(_ date: String) -> String {
            Format.received(UsageLineParser.date(date)!, now: UsageLineParser.date("2026-12-19T10:00:00Z")!, calendar: calendar)
        }
        #expect(text("2026-12-19T08:05:00Z") == "09:05")
        #expect(text("2026-12-18T22:30:00Z") == "hier")
        #expect(text("2026-12-12T08:00:00Z") == "12 déc.")
        #expect(text("2025-12-12T08:00:00Z") == "12 déc. 2025")
    }

    @Test(arguments: [("a@example.com", "a@example.com"), ("<a@example.com>", "a@example.com"), ("Léa <l@example.com>", "Léa")])
    func senderName(from: String, expected: String) {
        #expect(GmailMessage.displayName(from) == expected)
    }
}

struct GoogleLinksTests {
    private let links = GoogleLinks(account: "moi@example.com")!

    @Test(arguments: ["", "../x", "a1#b", "A1", "12 3", "é", String(repeating: "a", count: 33)])
    func suspiciousThreadIsRefused(id: String) { #expect(links.conversation(id) == nil) }

    @Test(arguments: [nil, "", "moi", "a@b@c", "a b@c"])
    func suspiciousAccountIsRefused(account: String?) { #expect(GoogleLinks(account: account) == nil) }

    @Test func eventLinkIsGoogleOnlyAndTargeted() {
        #expect(links.event("https://www.google.com/calendar/event?eid=abc%3D&authuser=0")?.absoluteString
                == "https://www.google.com/calendar/event?eid=abc%3D&authuser=moi%40example.com")
        for text in ["http://www.google.com/calendar", "https://google.com.pirate.test/", "https://evilgoogle.com/", "https://www.google.com@pirate.test/",
                     "https://www.google.com:8443/", "javascript:alert(1)", "file:///etc/passwd", ""] {
            #expect(links.event(text) == nil)
        }
    }

    @Test func meetingPrefersTheFirstSecureAddress() {
        #expect(GoogleLinks.meeting(["https://meet.google.com/abc"], links: links)?.absoluteString == "https://meet.google.com/abc?authuser=moi%40example.com")
        // Une adresse tierce ne reçoit jamais celle du compte.
        #expect(GoogleLinks.meeting([nil, "http://visio.test/1", "https://visio.test/2?pwd=x"], links: links)?.absoluteString == "https://visio.test/2?pwd=x")
        #expect(GoogleLinks.meeting(["zoommtg://visio.test"], links: links) == nil)
    }
}

struct CalendarTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()
    private func date(_ text: String) -> Date { UsageLineParser.date(text)! }

    private func summary(_ items: String, now: String = "2026-01-15T10:00:00Z") throws -> AgendaSummary {
        let list = try JSONDecoder().decode(CalendarEventList.self, from: Data("{\"items\":[\(items)]}".utf8))
        return AgendaSummary(events: list.events(calendar: calendar), now: date(now))
    }

    @Test func separatesOngoingFromNextAndSkipsCancelledDeclinedAndLocation() throws {
        let result = try summary("""
            {"summary":"Congés","start":{"date":"2026-01-15"},"end":{"date":"2026-01-16"}},
            {"summary":"Point","start":{"dateTime":"2026-01-15T10:30:00+01:00"},"end":{"dateTime":"2026-01-15T11:30:00+01:00"}},
            {"summary":"Annulé","status":"cancelled","start":{"dateTime":"2026-01-15T11:15:00+01:00"},"end":{"dateTime":"2026-01-15T12:00:00+01:00"}},
            {"summary":"Décliné","attendees":[{"self":true,"responseStatus":"declined"}],"start":{"dateTime":"2026-01-15T11:20:00+01:00"},"end":{"dateTime":"2026-01-15T12:00:00+01:00"}},
            {"summary":"Bureau","eventType":"workingLocation","start":{"dateTime":"2026-01-15T11:25:00+01:00"},"end":{"dateTime":"2026-01-15T18:00:00+01:00"}},
            {"attendees":[{"responseStatus":"declined"}],"start":{"dateTime":"2026-01-15T14:00:00Z"},"end":{"dateTime":"2026-01-15T15:00:00Z"}}
            """)
        #expect(result.current?.title == "Point")
        #expect(result.next == AgendaEvent(title: "", start: date("2026-01-15T14:00:00Z"),
                                           end: date("2026-01-15T15:00:00Z"), isAllDay: false))
    }

    @Test func allDayEventUsesLocalDay() throws {
        let item = #"{"summary":"Férié","start":{"date":"2026-01-16"},"end":{"date":"2026-01-17"}}"#
        // 23:30 UTC le 15 : déjà le 16 à Paris.
        #expect(try summary(item, now: "2026-01-15T23:30:00Z").current?.isAllDay == true)
        let next = try #require(try summary(item).next)
        #expect(Format.when(next, now: date("2026-01-15T10:00:00Z"), calendar: calendar) == "Demain, toute la journée")
    }

    @Test func formatsDayAndTime() {
        func when(_ start: String) -> String {
            let event = AgendaEvent(title: "", start: date(start), end: date(start), isAllDay: false)
            return Format.when(event, now: date("2026-01-15T10:00:00Z"), calendar: calendar)
        }
        #expect(when("2026-01-15T13:05:00Z") == "Aujourd’hui à 14:05")
        #expect(when("2026-01-19T08:00:00Z") == "lun. 19 janv. à 09:00")
    }

    @Test func fiveUpcomingWithLinks() throws {
        let items = (1...7).reversed().map { day in
            #"{"summary":"E\#(day)","htmlLink":"https://www.google.com/calendar/event?eid=\#(day)","conferenceData":{"entryPoints":[{"entryPointType":"phone","uri":"tel:1"},{"entryPointType":"video","uri":"https://visio.test/\#(day)"}]},"start":{"dateTime":"2026-02-0\#(day)T10:00:00Z"},"end":{"dateTime":"2026-02-0\#(day)T11:00:00Z"}}"#
        }
        let list = try JSONDecoder().decode(CalendarEventList.self, from: Data("{\"items\":[\(items.joined(separator: ","))]}".utf8))
        let events = list.events(calendar: calendar, links: GoogleLinks(account: "moi@example.com"))
        let result = AgendaSummary(events: events, now: date("2026-01-15T10:00:00Z"))
        #expect(result.upcoming.map(\.title) == ["E1", "E2", "E3", "E4", "E5"])
        #expect(result.next?.link?.host() == "www.google.com")
        #expect(result.next?.meeting?.absoluteString == "https://visio.test/1")
    }

    @Test func emptyAgenda() throws {
        #expect(try summary("") == AgendaSummary())
    }
}
