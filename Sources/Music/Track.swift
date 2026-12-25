import Foundation

/// Morceau annoncé par une source.
struct Track: Equatable, Sendable {
    enum Origin: Equatable, Sendable {
        /// Service de titres de la radio.
        case station
        /// Métadonnées du morceau lu par l'enceinte (Qobuz, etc.).
        case device
        /// Texte du flux : à confirmer par un catalogue avant tout envoi.
        case stream
    }

    var artist: String
    var title: String
    var album: String?
    var duration: TimeInterval?
    var startedAt: Date?
    var origin: Origin

    var key: String { TrackText.normalized(artist) + "|" + TrackText.normalized(title) }

    /// Même diffusion, et pas seulement même morceau.
    func isSamePlay(as other: Self) -> Bool {
        guard key == other.key else { return false }
        guard let startedAt, let start = other.startedAt else { return true }
        return abs(startedAt.timeIntervalSince(start)) < 60
    }
}

enum TrackText {
    /// Minuscules sans accents ni ponctuation.
    static func words(_ text: String) -> [Substring] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .replacing("&", with: " and ").replacing(/['’`]/, with: "")
            .split { !$0.isLetter && !$0.isNumber }
    }

    /// Forme de comparaison : sans parenthèses, « feat. » ni article initial.
    static func normalized(_ text: String) -> String {
        let bare = text.replacing(/\([^)]*\)|\[[^\]]*\]/, with: " ").replacing(/(?i)\s(?:feat|ft|featuring)\.?\s.*$/, with: "")
        var words = words(bare)
        if words.isEmpty { words = Self.words(text) }
        if words.count > 1, words.first == "the" { words.removeFirst() }
        return words.joined(separator: " ")
    }

    /// Texte ICY « Artiste - Titre ». nil pour un slogan, une publicité ou un nom de station.
    static func track(streamText: String, station: String) -> Track? {
        let parts = streamText.split(separator: " - ", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts.contains(where: { words($0).isEmpty }) else { return nil }
        let all = words(streamText)
        let adverts: Set<Substring> = ["pub", "publicite", "advert", "advertisement", "adbreak", "jingle", "spot", "promo", "commercial"]
        guard all.allSatisfy({ !adverts.contains($0) }) else { return nil }
        // Le nom de la station à la place de l'artiste ou du titre annonce un slogan ou une émission.
        let name = Set(words(station))
        for part in parts where !name.isEmpty {
            let words = Set(words(part))
            if words.isSubset(of: name) || name.isSubset(of: words) { return nil }
        }
        return Track(artist: parts[0], title: parts[1], origin: .stream)
    }
}
