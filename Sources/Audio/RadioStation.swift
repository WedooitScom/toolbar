import Foundation

/// Radio reliée aux deux annuaires : Airable pour l'enceinte, Radio Browser ou flux officiel pour le Mac.
struct RadioStation: Codable, Equatable, Hashable, Sendable, Identifiable {
    var title: String
    var airableID: String?
    var browserID: String?
    /// Flux public HTTPS. Ceux d'Airable sont réservés à l'enceinte.
    var stream: URL?

    var id: String { airableID ?? browserID ?? title }

    init(title: String, airableID: String? = nil, browserID: String? = nil, stream: URL? = nil) {
        (self.title, self.airableID, self.browserID, self.stream) = (title, airableID, browserID, stream)
    }

    private enum CodingKeys: String, CodingKey { case title, airableID, browserID, stream, id }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        // Première version des favoris : seul l'identifiant Airable était enregistré.
        airableID = try values.decodeIfPresent(String.self, forKey: .airableID) ?? values.decodeIfPresent(String.self, forKey: .id)
        browserID = try values.decodeIfPresent(String.self, forKey: .browserID)
        stream = try values.decodeIfPresent(URL.self, forKey: .stream)
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(title, forKey: .title)
        try values.encodeIfPresent(airableID, forKey: .airableID)
        try values.encodeIfPresent(browserID, forKey: .browserID)
        try values.encodeIfPresent(stream, forKey: .stream)
    }

    func isSame(as other: Self) -> Bool {
        (airableID != nil && airableID == other.airableID) || (browserID != nil && browserID == other.browserID)
            || (stream != nil && stream == other.stream)
    }
}

/// Source publique des titres d'une radio.
enum TitleSource: Hashable, Sendable {
    /// Service national et identifiant Radioplayer.
    case radioplayer(country: String, id: Int)
    case rfm(player: Int)
}

/// Radios dont le flux officiel et la source des titres ont été vérifiés.
enum RadioCatalog {
    static let stations: [(station: RadioStation, titles: TitleSource)] = [
        (RadioStation(title: "Classic 21 (RTBF)", airableID: "3955064438283444", browserID: "8a9c2648-0a9a-4af2-9523-6f0ad7f9e4e1",
                      stream: URL(string: "https://radios.rtbf.be/classic21-128.mp3")), .radioplayer(country: "056", id: 2)),
        (RadioStation(title: "RFM", airableID: "6969495512079448", browserID: "26e53a33-36a6-44de-a5e2-aa9083797e35",
                      stream: URL(string: "https://stream.rfm.fr/rfm.mp3")), .rfm(player: 1)),
        (RadioStation(title: "bel RTL Génération 80 90", airableID: "3881444309372455",
                      stream: URL(string: "https://audiostream.rtl.be/10/app-radio-contact")), .radioplayer(country: "056", id: 1143)),
    ]

    static func titles(for station: RadioStation) -> TitleSource? {
        stations.first { $0.station.isSame(as: station) }?.titles
    }

    /// Ajoute ce que le catalogue sait d'une radio connue d'un seul annuaire.
    static func completed(_ station: RadioStation) -> RadioStation {
        guard let known = stations.first(where: { $0.station.isSame(as: station) })?.station else { return station }
        return RadioStation(title: station.title, airableID: station.airableID ?? known.airableID,
                            browserID: station.browserID ?? known.browserID, stream: known.stream)
    }
}
