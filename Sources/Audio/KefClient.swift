import Foundation
import Network

enum KefError: Error, Equatable {
    case invalidHost
    case unreachable
    case localNetworkDenied
    case server(Int)
    case unreadable
    case radiosUnavailable
    case noStream
    case volumeAboveLimit

    var message: String {
        switch self {
        case .invalidHost: String(localized: "Adresse de l’enceinte invalide.")
        case .unreachable: String(localized: "Enceinte injoignable. Vérifiez qu’elle est branchée et sur le même réseau.")
        case .localNetworkDenied: String(localized: "Accès au réseau local refusé. Autorisez Toolbar dans Réglages Système > Confidentialité et sécurité > Réseau local.")
        case .server(let status): String(localized: "L’enceinte a refusé la demande (erreur \(status)).")
        case .unreadable: String(localized: "Réponse de l’enceinte illisible.")
        case .radiosUnavailable: String(localized: "Service de radios indisponible sur l’enceinte.")
        case .noStream: String(localized: "Flux introuvable pour cette radio.")
        case .volumeAboveLimit: String(localized: "Volume limité à \(KefClient.maximumVolume).")
        }
    }
}

enum KefSource: String, CaseIterable, Sendable {
    case wifi, tv, bluetooth, optical

    var title: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .tv: "TV"
        case .bluetooth: "Bluetooth"
        case .optical: String(localized: "Optique")
        }
    }
}

struct KefStatus: Equatable, Sendable {
    /// Source brute : l'enceinte en connaît d'autres que `KefSource`.
    var source: String
    var isStandby: Bool
    var volume: Int
    var isMuted: Bool
    var nowPlaying: NowPlaying
    var canPause: Bool
}

struct KefRadios: Equatable, Sendable {
    var favorites: [RadioStation] = []
    var recents: [RadioStation] = []
}

/// API HTTP locale des KEF LS50 Wireless II.
struct KefClient: Sendable {
    static let hostKey = "kefHost"
    static let defaultHost = "192.168.68.77"
    /// Plafond strict : aucune requête n'est envoyée au-delà.
    static let maximumVolume = 70

    private enum Path {
        static let volume = "player:volume"
        static let mute = "settings:/mediaPlayer/mute"
        static let source = "settings:/kef/play/physicalSource"
        static let player = "player:player/data"
        static let control = "player:player/control"
        static let radios = "ui:/airableradios"
    }

    var host: String
    var send: HTTPSend = HTTP.send

    static func configured(host: String? = UserDefaults.standard.string(forKey: hostKey)) -> Self {
        let host = (host ?? "").trimmingCharacters(in: .whitespaces)
        return Self(host: host.isEmpty ? defaultHost : host)
    }

    // MARK: - Lecture

    func status() async throws -> KefStatus {
        async let volumeValue = value(Path.volume)
        async let muteValue = value(Path.mute)
        async let sourceValue = value(Path.source)
        async let playerValue = value(Path.player)
        let (volume, mute, source, player) = try await (volumeValue, muteValue, sourceValue, playerValue)
        guard let volume = volume["i32_"]?.int, let mute = mute["bool_"]?.bool,
              let source = source["kefPhysicalSource"]?.string else { throw KefError.unreadable }
        let track = player["trackRoles"], metadata = track?["mediaData"]?["metaData"]
        let playback: NowPlaying.Playback = switch player["state"]?.string {
        case "playing": .playing
        case "paused": .paused
        default: .stopped
        }
        return KefStatus(
            source: source, isStandby: source == "standby", volume: volume, isMuted: mute,
            nowPlaying: NowPlaying(playback: playback, title: track?["title"]?.string, artist: metadata?["artist"]?.string,
                                   album: metadata?["album"]?.string,
                                   duration: player["status"]?["duration"]?.int.map { Double($0) / 1000 }.flatMap { $0 > 0 ? $0 : nil },
                                   isLive: metadata?["live"]?.bool ?? false, airableID: Self.airableID(track?["path"]?.string)),
            canPause: player["controls"]?["pause"]?.bool ?? false)
    }

    /// Favoris et historique de l'enceinte, repérés par la fin de leur chemin car les titres sont traduits.
    func radios() async throws -> KefRadios {
        let menu = try await rows(try await radioRoot(), to: 20)
        func stations(_ name: String) async throws -> [RadioStation] {
            guard let path = menu["rows"]?.array?.compactMap({ $0["path"]?.string })
                .first(where: { $0.hasSuffix("/radios/" + name) }) else { return [] }
            return Self.stations(try await rows(path, to: 30))
        }
        async let favorites = stations("favorites")
        async let recents = stations("history")
        return try await KefRadios(favorites: favorites, recents: recents)
    }

    func searchRadios(_ query: String, limit: Int = 10) async throws -> [RadioStation] {
        let path = try await radioRoot() + "/search\\?q\\=" + HTTP.escape(query, keeping: "/")
        return Array(Self.stations(try await rows(path, to: limit + 3)).prefix(limit))
    }

    /// Les filtres et sous-menus n'ont pas d'identifiant de radio.
    private static func stations(_ container: JSONValue) -> [RadioStation] {
        (container["rows"]?.array ?? []).compactMap { row in
            guard let title = row["title"]?.string, let id = airableID(row["path"]?.string) else { return nil }
            return RadioStation(title: title, airableID: id)
        }
    }

    private static func airableID(_ path: String?) -> String? {
        guard let path, let range = path.range(of: "/id/airable/radio/") else { return nil }
        let id = String(path[range.upperBound...])
        return id.isEmpty || !id.allSatisfy(\.isNumber) ? nil : id
    }

    // MARK: - Commandes

    func play(airableID id: String) async throws {
        // Le serveur Airable est propre à l'enceinte, l'identifiant de la radio ne l'est pas.
        guard let root = URL(string: String(try await radioRoot().dropFirst("airable:".count))), let server = root.host() else {
            throw KefError.radiosUnavailable
        }
        let container = try await rows("airable:https://\(server)/id/airable/radio/\(id)", to: 10)
        guard let rows = container["rows"]?.array, let index = rows.firstIndex(where: { $0["type"]?.string == "audio" }),
              let roles = container["roles"] else { throw KefError.noStream }
        try await set(Path.control, role: "activate", .object([
            "control": .string("play"), "type": .string("itemInContainer"), "index": .int(Int64(index)),
            "version": container["rowsVersion"] ?? .int(0), "mediaRoles": roles, "trackRoles": rows[index],
        ]))
    }

    /// Lecture, pause, ou arrêt pour un direct. Sur cette API, « pause » bascule entre lecture et pause.
    func togglePlayback() async throws {
        let player = try await value(Path.player)
        let mustStop = player["state"]?.string == "playing" && player["controls"]?["pause"]?.bool != true
        try await control(mustStop ? "stop" : "pause")
    }

    /// N'envoie rien si l'enceinte ne joue pas (« pause » relancerait la lecture) ou diffuse une autre entrée.
    func stopPlayback() async throws {
        guard try await value(Path.source)["kefPhysicalSource"]?.string == KefSource.wifi.rawValue else { return }
        let player = try await value(Path.player)
        guard player["state"]?.string == "playing" else { return }
        try await control(player["controls"]?["pause"]?.bool == true ? "pause" : "stop")
    }

    func next() async throws { try await control("next") }
    func previous() async throws { try await control("previous") }

    func setVolume(_ volume: Int) async throws {
        guard (0...Self.maximumVolume).contains(volume) else { throw KefError.volumeAboveLimit }
        try await set(Path.volume, role: "value", .object(["type": .string("i32_"), "i32_": .int(Int64(volume))]))
    }

    func setMuted(_ muted: Bool) async throws {
        try await set(Path.mute, role: "value", .object(["type": .string("bool_"), "bool_": .bool(muted)]))
    }

    func setSource(_ source: KefSource) async throws { try await setSource(source.rawValue) }
    func setPower(_ isOn: Bool) async throws { try await setSource(isOn ? "powerOn" : "standby") }

    private func setSource(_ source: String) async throws {
        try await set(Path.source, role: "value",
                      .object(["type": .string("kefPhysicalSource"), "kefPhysicalSource": .string(source)]))
    }

    private func control(_ name: String) async throws {
        try await set(Path.control, role: "activate", .object(["control": .string(name)]))
    }

    // MARK: - Requêtes

    private func value(_ path: String) async throws -> JSONValue {
        guard let value = try await get("getData", [("path", path), ("roles", "value")]).array?.first else {
            throw KefError.unreadable
        }
        return value
    }

    private func rows(_ path: String, to last: Int) async throws -> JSONValue { try await follow(path, to: last).container }

    private func radioRoot() async throws -> String {
        let path = try await follow(Path.radios, to: 1).path
        guard path.hasPrefix("airable:http") else { throw KefError.radiosUnavailable }
        return path
    }

    /// Suit les redirections internes de l'enceinte.
    private func follow(_ path: String, to last: Int) async throws -> (path: String, container: JSONValue) {
        var path = path
        for _ in 0..<5 {
            let container = try await get("getRows", [("path", path), ("roles", "@all"), ("from", "0"), ("to", String(last))])
            guard let redirect = container["rowsRedirect"]?.string, !redirect.isEmpty else { return (path, container) }
            path = redirect
        }
        throw KefError.unreadable
    }

    private func get(_ endpoint: String, _ items: [(String, String)]) async throws -> JSONValue {
        let data = try await perform(URLRequest(url: try url(endpoint + "?" + HTTP.query(items))))
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { throw KefError.unreadable }
        return value
    }

    private func set(_ path: String, role: String, _ value: JSONValue) async throws {
        var request = URLRequest(url: try url("setData"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(JSONValue.object([
            "path": .string(path), "role": .string(role), "value": value,
        ]))
        _ = try await perform(request)
    }

    private func url(_ suffix: String) throws -> URL {
        // Une adresse seule : ni chemin, ni identifiants.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-:"))
        guard !host.isEmpty, host.unicodeScalars.allSatisfy(allowed.contains),
              let url = URL(string: "http://\(host)/api/\(suffix)") else { throw KefError.invalidHost }
        return url
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        var request = request
        request.timeoutInterval = 6
        let data: Data, response: URLResponse
        do { (data, response) = try await send(request) } catch is CancellationError { throw CancellationError() } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw Self.isLocalNetworkDenied(error) ? KefError.localNetworkDenied : .unreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw KefError.unreadable }
        guard status == 200 else { throw KefError.server(status) }
        return data
    }

    /// macOS ne signale ce refus que dans le détail de l'erreur réseau.
    static func isLocalNetworkDenied(_ error: any Error) -> Bool {
        let error = error as NSError
        let path = error.userInfo["_NSURLErrorNWPathKey"]
        if let path = path as? NWPath, path.unsatisfiedReason == .localNetworkDenied { return true }
        if let path, String(describing: path).localizedCaseInsensitiveContains("local network prohibited") { return true }
        return error.underlyingErrors.contains(where: isLocalNetworkDenied)
    }
}
