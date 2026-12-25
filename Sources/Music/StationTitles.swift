import Foundation

/// Titres publiés par les radios. Services publics mais non documentés : peu de requêtes, échec silencieux.
actor StationTitles {
    private struct Entry {
        var tracks: [Track]
        var nextRead: Date
    }

    private let send: HTTPSend
    private var entries: [TitleSource: Entry] = [:]

    init(send: @escaping HTTPSend = HTTP.send) { self.send = send }

    /// Morceau à l'antenne, nil pendant une émission, une publicité ou si la source ne répond pas.
    func current(_ source: TitleSource, now: Date = .now) async -> Track? {
        if entries[source].map({ $0.nextRead <= now }) ?? true {
            // Réservé avant l'attente : deux appels rapprochés ne font qu'une requête.
            entries[source, default: Entry(tracks: [], nextRead: now)].nextRead = now.addingTimeInterval(60)
            if let tracks = await read(source) {
                // Prochaine lecture à la fin du morceau, sinon toutes les minutes.
                let wait = Self.playing(tracks, at: now).flatMap { track in
                    track.startedAt.map { $0.addingTimeInterval((track.duration ?? 0) + 8).timeIntervalSince(now) }
                } ?? 60
                entries[source] = Entry(tracks: tracks, nextRead: now.addingTimeInterval(min(max(wait, 25), 300)))
            }
        }
        return Self.playing(entries[source]?.tracks ?? [], at: now)
    }

    /// Un titre dépassé ne reste pas affiché.
    static func playing(_ tracks: [Track], at now: Date) -> Track? {
        tracks.last { track in
            guard let start = track.startedAt, let duration = track.duration else { return false }
            return start <= now.addingTimeInterval(5) && now < start.addingTimeInterval(duration + 15)
        }
    }

    private func read(_ source: TitleSource) async -> [Track]? {
        var request = URLRequest(url: source.url)
        request.timeoutInterval = 10
        request.setValue(HTTP.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await send(request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return source.tracks(data)?.sorted { $0.startedAt! < $1.startedAt! }
    }
}

extension TitleSource {
    var url: URL {
        switch self {
        case .radioplayer(let country, let id):
            URL(string: "https://core-search.radioplayer.cloud/\(country)/qp/v4/events/?rpId=\(id)")!
        case .rfm(let player):
            URL(string: "https://www.rfm.fr/cetait-quoi-ce-titre/history?idplayer=\(player)&player_id=\(player)&limit=3")!
        }
    }

    /// Morceaux datés seulement ; les émissions et les entrées incomplètes sont ignorées. nil si le format est inconnu.
    func tracks(_ data: Data) -> [Track]? {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        switch self {
        case .radioplayer:
            guard let results = root["results"] else { return nil }
            return ((results["previous"]?.array ?? []) + [results["now"]].compactMap { $0 }).compactMap { event in
                guard event["song"]?.bool == true,
                      let start = event["startTime"]?.string.flatMap(Double.init), let stop = event["stopTime"]?.string.flatMap(Double.init)
                else { return nil }
                return Self.track(event["artistName"]?.string, event["name"]?.string, start: Date(timeIntervalSince1970: start), duration: stop - start)
            }
        case .rfm:
            guard let items = root["nowplaying"]?.array else { return nil }
            return items.compactMap { item in
                guard let raw = item["raw"], raw["type"]?.string == "song",
                      let start = raw["time"]?.string.flatMap({ try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }),
                      let duration = raw["duration"]?.string.flatMap(Self.seconds) else { return nil }
                return Self.track(raw["artist"]?.string, raw["title"]?.string, start: start, duration: duration)
            }
        }
    }

    private static func track(_ artist: String?, _ title: String?, start: Date, duration: TimeInterval) -> Track? {
        // Au-delà de 20 minutes, c'est une émission déclarée comme morceau.
        guard let artist = artist?.trimmingCharacters(in: .whitespaces), let title = title?.trimmingCharacters(in: .whitespaces),
              !artist.isEmpty, !title.isEmpty, duration > 0, duration < 1200 else { return nil }
        return Track(artist: artist, title: title, duration: duration, startedAt: start, origin: .station)
    }

    /// « 00:03:41 ».
    private static func seconds(_ text: String) -> TimeInterval? {
        let parts = text.split(separator: ":").map { Double($0) }
        guard parts.count == 3, let hours = parts[0], let minutes = parts[1], let seconds = parts[2] else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }
}
