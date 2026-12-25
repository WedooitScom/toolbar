import Foundation
import Testing
@testable import ToolbarKit

/// Préférences en mémoire : rien n'est écrit dans ~/Library/Preferences.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func set(_ value: Double, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    /// Le domaine propre de l'app, sans les valeurs globales du système.
    override func persistentDomain(forName domainName: String) -> [String: Any]? { values }
}

/// Enceinte simulée, calquée sur la forme des réponses réelles.
enum FakeSpeaker {
    static let root = "airable:https://1.airable.io/airable/radios"
    static let denied = URLError(.notConnectedToInternet, userInfo: ["_NSURLErrorNWPathKey": "unsatisfied (Local network prohibited)"])
    static let audioRow = #"{"type":"audio","title":"Radio Test","path":"airable:https://1.airable.io/id/airable/radio/42","mediaData":{"resources":[{"bitRate":160000,"uid":"0"}],"metaData":{"live":true}}}"#

    static func send(source: String = "wifi", state: String = "playing", controls: String = "{}", volume: Int = 27,
                     failure: URLError? = nil, onPost: @escaping @Sendable (JSONValue) -> Void = { _ in }) -> HTTPSend {
        { request in
            if let failure { throw failure }
            let url = request.url!
            func reply(_ body: String) -> (Data, URLResponse) {
                (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if request.httpMethod == "POST" {
                #expect(url.path() == "/api/setData")
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
                onPost(try JSONDecoder().decode(JSONValue.self, from: request.httpBody!))
                return reply("{}")
            }
            let path = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "path" }!.value!
            func station(_ id: Int, _ title: String) -> String {
                #"{"title":"\#(title)","type":"container","path":"airable:https://1.airable.io/id/airable/radio/\#(id)"}"#
            }
            return switch path {
            case "player:volume": reply(#"[{"type":"i32_","i32_":\#(volume)}]"#)
            case "settings:/mediaPlayer/mute": reply(#"[{"bool_":false,"type":"bool_"}]"#)
            case "settings:/kef/play/physicalSource": reply(#"[{"type":"kefPhysicalSource","kefPhysicalSource":"\#(source)"}]"#)
            case "player:player/data":
                reply(source == "wifi" ? #"[{"state":"\#(state)","controls":\#(controls),"trackRoles":\#(audioRow)}]"#
                                       : #"[{"state":"stopped","trackRoles":{}}]"#)
            case "ui:/airableradios": reply(#"{"rowsRedirect":"airable:linkService_airable.radios"}"#)
            case "airable:linkService_airable.radios": reply(#"{"rowsRedirect":"\#(root)"}"#)
            case root: reply(#"{"rows":[{"title":"Favorieten","path":"\#(root)/favorites"},{"title":"Geschiedenis","path":"\#(root)/history"},{"title":"X","path":"\#(root)/popular"}]}"#)
            case root + "/favorites": reply(#"{"rowsCount":0,"rows":[]}"#)
            case root + "/history": reply(#"{"rows":[\#(station(6_969_495_512_079_448, "RFM")),\#(station(42, "Radio Test"))]}"#)
            case root + #"/search\?q\=%C3%A9t%C3%A9%20%26%20co/1"#:
                reply(#"{"rows":[{"title":"Par genre","path":"\#(root)/filter/genres\\?q\\=x"},\#(station(42, "Radio Test"))]}"#)
            case "airable:https://1.airable.io/id/airable/radio/42":
                reply(#"{"roles":{"title":"Radio Test","path":"p"},"rows":[{"type":"container","title":"Groupe"},\#(audioRow)]}"#)
            case "airable:https://1.airable.io/id/airable/radio/43": reply(#"{"roles":{},"rows":[{"type":"container"}]}"#)
            default: (Data(), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!)
            }
        }
    }
}

final class Posts: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [JSONValue] = []
    func add(_ value: JSONValue) { lock.withLock { values.append(value) } }
    var all: [JSONValue] { lock.withLock { values } }
}

private func json(_ text: String) -> JSONValue { try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }

/// Les corps attendus ont été enregistrés en lançant kef.py contre un serveur local.
struct KefClientTests {
    private let posts = Posts()

    private func client(state: String = "playing", controls: String = "{}") -> KefClient {
        KefClient(host: "enceinte.test", send: FakeSpeaker.send(state: state, controls: controls, onPost: posts.add))
    }

    private func control(_ name: String) -> JSONValue {
        json(#"{"path":"player:player/control","role":"activate","value":{"control":"\#(name)"}}"#)
    }

    @Test func playbackCommands() async throws {
        try await client(controls: #"{"pause":true}"#).togglePlayback()
        try await client().togglePlayback()
        try await client(state: "paused").togglePlayback()
        try await client().next()
        try await client().previous()
        #expect(posts.all == ["pause", "stop", "pause", "next", "previous"].map(control))
    }

    @Test func settings() async throws {
        try await client().setVolume(35)
        try await client().setMuted(true)
        try await client().setMuted(false)
        try await client().setSource(.tv)
        try await client().setPower(false)
        try await client().setPower(true)
        #expect(posts.all == [
            json(#"{"path":"player:volume","role":"value","value":{"type":"i32_","i32_":35}}"#),
            json(#"{"path":"settings:/mediaPlayer/mute","role":"value","value":{"type":"bool_","bool_":true}}"#),
            json(#"{"path":"settings:/mediaPlayer/mute","role":"value","value":{"type":"bool_","bool_":false}}"#),
            json(#"{"path":"settings:/kef/play/physicalSource","role":"value","value":{"type":"kefPhysicalSource","kefPhysicalSource":"tv"}}"#),
            json(#"{"path":"settings:/kef/play/physicalSource","role":"value","value":{"type":"kefPhysicalSource","kefPhysicalSource":"standby"}}"#),
            json(#"{"path":"settings:/kef/play/physicalSource","role":"value","value":{"type":"kefPhysicalSource","kefPhysicalSource":"powerOn"}}"#),
        ])
    }

    @Test func volumeAboveTheLimitIsNeverSent() async throws {
        try await client().setVolume(70)
        for volume in [71, 100, -1] {
            await #expect(throws: KefError.volumeAboveLimit) { try await client().setVolume(volume) }
        }
        #expect(posts.all.count == 1)
    }

    @Test func playsARadioLikeTheScript() async throws {
        try await client().play(airableID: "42")
        #expect(posts.all == [json(#"{"path":"player:player/control","role":"activate","value":{"control":"play","type":"itemInContainer","index":1,"version":0,"mediaRoles":{"title":"Radio Test","path":"p"},"trackRoles":\#(FakeSpeaker.audioRow)}}"#)])
        await #expect(throws: KefError.noStream) { try await client().play(airableID: "43") }
        #expect(posts.all.count == 1)
    }

    @Test func readsStatusAndRadios() async throws {
        let status = try await client().status()
        #expect(status == KefStatus(source: "wifi", isStandby: false, volume: 27, isMuted: false,
                                    nowPlaying: NowPlaying(playback: .playing, title: "Radio Test", isLive: true, airableID: "42"), canPause: false))
        let radios = try await client().radios()
        #expect(radios == KefRadios(favorites: [], recents: [.init(title: "RFM", airableID: "6969495512079448"), .init(title: "Radio Test", airableID: "42")]))
        #expect(try await client().searchRadios("été & co/1") == [.init(title: "Radio Test", airableID: "42")])
        #expect(posts.all.isEmpty)
    }

    @Test func errorsAreDistinguished() async {
        func status(_ failure: URLError) async throws { _ = try await KefClient(host: "enceinte.test", send: FakeSpeaker.send(failure: failure)).status() }
        await #expect(throws: KefError.unreachable) { try await status(URLError(.timedOut)) }
        await #expect(throws: KefError.localNetworkDenied) { try await status(FakeSpeaker.denied) }
        await #expect(throws: KefError.invalidHost) { _ = try await KefClient(host: "a/b@c", send: FakeSpeaker.send()).status() }
        #expect(KefClient.configured(host: " ").host == KefClient.defaultHost)
    }
}

@MainActor
struct SpeakerModelTests {
    private let posts = Posts()

    private func model(volume: Int = 27, failure: URLError? = nil) -> SpeakerModel {
        let send = FakeSpeaker.send(volume: volume, failure: failure, onPost: posts.add)
        let delays = SpeakerModel.Delays(tab: .seconds(60), drawer: .seconds(60), volume: .milliseconds(40), settle: .milliseconds(1))
        return SpeakerModel(delays: delays) {
            KefClient(host: "enceinte.test", send: send)
        }
    }

    private var sentVolumes: [Int] { posts.all.compactMap { $0["value"]?["i32_"]?.int } }

    @Test func nothingIsWrittenBeforeTheRealStateIsKnown() async throws {
        let model = model()
        model.setVolume(30)
        model.toggleMute()
        model.togglePlayback()
        model.play(RadioFavorites.initial[0])
        try await Task.sleep(for: .milliseconds(120))
        #expect(posts.all.isEmpty)
        #expect(model.volume == nil)
        #expect(model.startingStation == nil)
    }

    @Test func draggingSendsOnlyTheLastVolumeWithinTheLimit() async throws {
        let model = model()
        await model.refresh()
        for volume in [30, 45, 99] { model.setVolume(volume) }
        #expect(model.volume == 70)
        try await Task.sleep(for: .milliseconds(200))
        #expect(sentVolumes == [70])
        #expect(model.pendingVolume == nil)
    }

    @Test func pollsOnlyWhenVisible() async throws {
        let model = model()
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.status == nil)
        model.setVisibility(.tab)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.status?.volume == 27)
        #expect(model.radios == KefRadios())
        model.setVisibility(.drawer)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.radios.recents.count == 2)
        model.setVisibility(.hidden)
        #expect(model.status == nil)
        #expect(posts.all.isEmpty)
    }

    @Test func failureIsShown() async {
        let model = model(failure: URLError(.cannotConnectToHost))
        await model.refresh()
        #expect(model.problem == .unreachable)
        #expect(model.status == nil)
    }
}

@MainActor
struct RadioFavoritesTests {
    @Test func prefilledEditableAndRemembered() {
        let defaults = MemoryDefaults()
        let favorites = RadioFavorites(defaults: defaults)
        #expect(favorites.stations.map(\.title) == ["Classic 21 (RTBF)", "RFM", "bel RTL Génération 80 90"])
        favorites.move(favorites.stations[2], by: -1)
        favorites.move(favorites.stations[0], by: -1)
        favorites.toggle(RadioStation(title: "Radio Test", airableID: "42"))
        favorites.toggle(favorites.stations[0])
        #expect(RadioFavorites(defaults: defaults).stations.map(\.title) == ["bel RTL Génération 80 90", "RFM", "Radio Test"])
        favorites.stations.forEach(favorites.toggle)
        #expect(RadioFavorites(defaults: defaults).stations.isEmpty)
    }
}
