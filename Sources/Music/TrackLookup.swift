import Foundation

struct TrackDetails: Equatable, Sendable {
    /// Le morceau a été retrouvé à l'identique dans un catalogue.
    var isConfirmed = false
    var artist: String?
    var title: String?
    var album: String?
    var year: Int?
    var duration: TimeInterval?
    var artistImage: URL?
    var cover: URL?
}

/// Photo et informations, depuis les API publiques de Deezer et d'iTunes. Seuls l'artiste et le titre sont envoyés.
/// Au moindre doute, rien : des initiales valent mieux qu'un mauvais visage.
struct TrackLookup: Sendable {
    var send: HTTPSend = HTTP.send

    func details(artist: String, title: String) async -> TrackDetails {
        async let deezer = deezerTrack(artist, title)
        async let itunes = itunesTrack(artist, title)
        var details = await deezer ?? TrackDetails()
        if let other = await itunes {
            details.isConfirmed = true
            details.artist = details.artist ?? other.artist
            details.title = details.title ?? other.title
            details.album = details.album ?? other.album
            details.duration = details.duration ?? other.duration
            details.cover = details.cover ?? other.cover
            details.year = other.year
        }
        if details.artistImage == nil { details.artistImage = await deezerArtist(artist) }
        return details
    }

    private struct DeezerArtist: Decodable {
        var name: String
        var picture_medium: String?
        var nb_fan: Int?

        /// Sans photo, Deezer renvoie une silhouette dont l'adresse n'a pas d'empreinte.
        var image: URL? { picture_medium.flatMap { $0.contains("/artist//") ? nil : TrackLookup.imageURL($0) } }
    }

    private struct List<Item: Decodable>: Decodable { var data: [Item] }

    private func deezerTrack(_ artist: String, _ title: String) async -> TrackDetails? {
        struct Item: Decodable {
            struct Album: Decodable {
                var title: String?
                var cover_medium: String?
            }
            var title: String
            var title_short: String?
            var title_version: String?
            var duration: Int?
            var artist: DeezerArtist
            var album: Album?
        }
        func quoted(_ text: String) -> String { text.replacing("\"", with: " ") }
        let query = "artist:\"\(quoted(TrackText.normalized(artist)))\" track:\"\(quoted(TrackText.normalized(title)))\""
        func search(_ query: String) async -> [Item]? {
            await get("https://api.deezer.com/search/track", [("q", query), ("limit", "10")], as: List<Item>.self)?
                .data.filter { Self.matches($0.artist.name, $0.title, artist, title) }
        }
        guard var matches = await search(query) else { return nil }
        // La recherche exacte ignore « Rockit » pour « ROCK IT », la recherche libre le trouve.
        if matches.isEmpty { matches = await search("\(artist) \(title)") ?? [] }
        // La version d'origine d'abord : les autres ont une autre durée.
        guard let item = matches.first(where: { ($0.title_version ?? "").isEmpty }) ?? matches.first else { return nil }
        return TrackDetails(isConfirmed: true, artist: item.artist.name, title: item.title_short ?? item.title, album: item.album?.title,
                            duration: item.duration.flatMap { $0 > 0 ? Double($0) : nil }, artistImage: item.artist.image,
                            cover: item.album?.cover_medium.flatMap(Self.imageURL))
    }

    private func deezerArtist(_ artist: String) async -> URL? {
        let list = await get("https://api.deezer.com/search/artist", [("q", artist), ("limit", "10")], as: List<DeezerArtist>.self)
        let matches = (list?.data ?? []).filter { TrackText.normalized($0.name) == TrackText.normalized(artist) }
            .sorted { ($0.nb_fan ?? 0) > ($1.nb_fan ?? 0) }
        // Homonymes : seulement si l'un est incomparablement plus connu.
        guard let first = matches.first, matches.count == 1 || (first.nb_fan ?? 0) > 20 * max(matches[1].nb_fan ?? 0, 1) else { return nil }
        return first.image
    }

    private func itunesTrack(_ artist: String, _ title: String) async -> TrackDetails? {
        struct Reply: Decodable {
            struct Item: Decodable {
                var artistName: String?
                var trackName: String?
                var collectionName: String?
                var artworkUrl100: String?
                var releaseDate: String?
                var trackTimeMillis: Int?
            }
            var results: [Item]
        }
        let reply = await get("https://itunes.apple.com/search", [
            ("term", "\(artist) \(title)"), ("media", "music"), ("entity", "song"), ("limit", "10"),
        ], as: Reply.self)
        guard let item = reply?.results.first(where: { Self.matches($0.artistName ?? "", $0.trackName ?? "", artist, title) }) else { return nil }
        return TrackDetails(isConfirmed: true, artist: item.artistName, title: item.trackName, album: item.collectionName,
                            year: item.releaseDate.flatMap { Int($0.prefix(4)) }, duration: item.trackTimeMillis.map { Double($0) / 1000 },
                            cover: item.artworkUrl100.flatMap { Self.imageURL($0.replacing("100x100", with: "250x250")) })
    }

    /// Une reprise, un karaoké ou un enregistrement public non annoncé n'est pas le même morceau.
    /// Seuls les espaces du titre sont ignorés : les radios écrivent « ROCK IT », les catalogues « Rockit ».
    static func matches(_ foundArtist: String, _ foundTitle: String, _ artist: String, _ title: String) -> Bool {
        let wanted = TrackText.normalized(artist)
        guard !wanted.isEmpty, TrackText.normalized(foundArtist) == wanted,
              TrackText.normalized(foundTitle).replacing(" ", with: "") == TrackText.normalized(title).replacing(" ", with: "") else { return false }
        let versions: Set<Substring> = ["live", "karaoke", "remix", "instrumental", "acoustic", "cover", "tribute"]
        return versions.intersection(TrackText.words(foundTitle)).isSubset(of: TrackText.words(title))
    }

    /// Uniquement les serveurs d'images de Deezer et d'Apple.
    static func imageURL(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", let host = url.host(),
              host.hasSuffix(".dzcdn.net") || host.hasSuffix(".mzstatic.com") else { return nil }
        return url
    }

    private func get<Value: Decodable>(_ address: String, _ items: [(String, String)], as type: Value.Type) async -> Value? {
        var request = URLRequest(url: URL(string: "\(address)?\(HTTP.query(items))")!)
        request.timeoutInterval = 8
        request.setValue(HTTP.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await send(request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
