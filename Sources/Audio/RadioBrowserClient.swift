import Foundation

/// Annuaire libre Radio Browser, pour les flux écoutés sur le Mac.
struct RadioBrowserClient: Sendable {
    var send: HTTPSend = HTTP.send

    /// Flux HTTPS en service seulement : l'app n'autorise pas le HTTP en clair hors du réseau local.
    func search(_ name: String, limit: Int = 10) async throws -> [RadioStation] {
        struct Station: Decodable {
            var stationuuid: String
            var name: String
            var url_resolved: String
        }
        var request = URLRequest(url: URL(string: "https://all.api.radio-browser.info/json/stations/search?" + HTTP.query([
            ("name", name), ("is_https", "true"), ("hidebroken", "true"), ("order", "clickcount"), ("reverse", "true"),
            ("limit", String(limit)),
        ]))!)
        request.timeoutInterval = 15
        request.setValue(HTTP.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await send(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode([Station].self, from: data).compactMap { station in
            guard let stream = URL(string: station.url_resolved), stream.scheme == "https" else { return nil }
            return RadioStation(title: station.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                browserID: station.stationuuid, stream: stream)
        }
    }
}

enum RadioSearch {
    /// Relie deux fiches si leurs noms ont exactement les mêmes mots et qu'aucune autre ne s'y confond.
    static func merge(speaker: [RadioStation], browser: [RadioStation]) -> [RadioStation] {
        func words(_ station: RadioStation) -> Set<Substring> { Set(TrackText.words(station.title)) }
        var rest = browser.map(RadioCatalog.completed)
        var result: [RadioStation] = []
        for station in speaker.map(RadioCatalog.completed) {
            if station.stream != nil {
                rest.removeAll { $0.isSame(as: station) }
                result.append(station)
                continue
            }
            let matches = rest.filter { $0.airableID == nil && words($0) == words(station) }
            if matches.count == 1, speaker.count(where: { words($0) == words(station) }) == 1 {
                rest.removeAll { $0 == matches[0] }
                result.append(RadioStation(title: station.title, airableID: station.airableID,
                                           browserID: matches[0].browserID, stream: matches[0].stream))
            } else {
                result.append(station)
            }
        }
        return result + rest.filter { candidate in !result.contains { $0.isSame(as: candidate) } }
    }
}
