import AppKit
import Testing
@testable import ToolbarKit

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func reply(_ body: String, _ request: URLRequest, status: Int = 200) -> (Data, URLResponse) {
    (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
}

final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [URLRequest] = []
    func add(_ value: URLRequest) { lock.withLock { values.append(value) } }
    var all: [URLRequest] { lock.withLock { values } }
}

private func radioplayer(_ now: String, previous: String = "") -> String {
    #"{"results":{"previous":[\#(previous)],"now":\#(now),"next":[]},"total":2}"#
}

private func song(_ artist: String, _ title: String, start: Int, stop: Int) -> String {
    #"{"type":"PE_E","song":true,"artistName":"\#(artist)","name":"\#(title)","startTime":"\#(start)","stopTime":"\#(stop)"}"#
}

struct RadioStationTests {
    @Test func firstVersionOfFavoritesStillLoads() throws {
        let old = Data(#"[{"id":"6969495512079448","title":"RFM"},{"id":"42","title":"Radio Test"}]"#.utf8)
        let stations = try JSONDecoder().decode([RadioStation].self, from: old).map(RadioCatalog.completed)
        #expect(stations.map(\.airableID) == ["6969495512079448", "42"])
        #expect(stations[0].stream?.scheme == "https")
        #expect(stations[1].stream == nil)
        #expect(try JSONDecoder().decode([RadioStation].self, from: JSONEncoder().encode(stations)) == stations)
    }

    @Test func catalogIsCompleteAndEncrypted() {
        for (station, titles) in RadioCatalog.stations {
            #expect(station.stream?.scheme == "https" && station.airableID != nil)
            #expect(titles.url.scheme == "https")
        }
    }

    @Test func directoriesAreLinkedOnlyWithoutDoubt() {
        let url = URL(string: "https://flux.test/a")!
        let speaker = [RadioStation(title: "Radio Test", airableID: "42"), RadioStation(title: "Jazz FM", airableID: "7")]
        let browser = [RadioStation(title: "radio  TEST!", browserID: "a", stream: url),
                       RadioStation(title: "Jazz FM", browserID: "b", stream: url.appending(path: "1")),
                       RadioStation(title: "Jazz-FM", browserID: "c", stream: url.appending(path: "2"))]
        let merged = RadioSearch.merge(speaker: speaker, browser: browser)
        #expect(merged.count == 4)
        #expect(merged[0] == RadioStation(title: "Radio Test", airableID: "42", browserID: "a", stream: url))
        #expect(merged[1].stream == nil)
    }

    @Test func directorySearchKeepsOnlyEncryptedStreams() async throws {
        let requests = Requests()
        let client = RadioBrowserClient { request in
            requests.add(request)
            return reply(#"[{"stationuuid":"a","name":" Une ","url_resolved":"https://flux.test/a"},{"stationuuid":"b","name":"Deux","url_resolved":"http://flux.test/b"}]"#, request)
        }
        #expect(try await client.search("été & co").map(\.title) == ["Une"])
        #expect(requests.all[0].value(forHTTPHeaderField: "User-Agent") == "Toolbar/1.0")
        #expect(requests.all[0].url?.query()?.contains("name=%C3%A9t%C3%A9%20%26%20co") == true)
    }
}

struct TitleTests {
    @Test func radioplayerKeepsOnlySongs() throws {
        let source = TitleSource.radioplayer(country: "056", id: 2)
        let programme = #"{"type":"PI","name":"Émission","startTime":"1000","stopTime":"9000"}"#
        let tracks = try #require(source.tracks(Data(radioplayer(programme, previous: song("Artiste", "Titre", start: 1000, stop: 1240)).utf8)))
        #expect(tracks == [Track(artist: "Artiste", title: "Titre", duration: 240, startedAt: Date(timeIntervalSince1970: 1000), origin: .station)])
        #expect(source.tracks(Data("<html>".utf8)) == nil)
    }

    @Test func rfmKeepsOnlySongs() throws {
        func item(_ type: String, _ title: String) -> String {
            #"{"artist":"X","title":"X","raw":{"artist":"Artiste","title":"\#(title)","time":"2026-12-19T18:55:11.000Z","duration":"00:03:41","type":"\#(type)"}}"#
        }
        let body = #"{"nowplaying":[\#(item("song", "Titre")),\#(item("jingle", "Pub"))]}"#
        let tracks = try #require(TitleSource.rfm(player: 1).tracks(Data(body.utf8)))
        #expect(tracks.map(\.title) == ["Titre"])
        #expect(tracks[0].duration == 221)
        #expect(tracks[0].startedAt == Date(timeIntervalSince1970: 1_797_706_511))
    }

    @Test func oneRequestPerSongAndSilentFailure() async {
        let requests = Requests()
        let start = Int(t0.timeIntervalSince1970)
        let titles = StationTitles { request in
            requests.add(request)
            if requests.all.count > 1 { throw URLError(.timedOut) }
            return reply(radioplayer(song("Artiste", "Titre", start: start, stop: start + 200)), request)
        }
        let source = TitleSource.radioplayer(country: "056", id: 2)
        for second in stride(from: 0.0, through: 200, by: 10) {
            #expect(await titles.current(source, now: t0.addingTimeInterval(second))?.title == "Titre")
        }
        #expect(requests.all.count == 1)
        // Source en panne : le titre dépassé disparaît, sans erreur.
        #expect(await titles.current(source, now: t0.addingTimeInterval(230)) == nil)
        #expect(await titles.current(source, now: t0.addingTimeInterval(240)) == nil)
        #expect(requests.all.count == 2)
    }

    @Test(arguments: ["Classic21", "RFM - Le Meilleur De La Musique", "AD", "Publicité - Marque", "", " - ", "Radio Test - Titre", "Artiste - Radio Test", "Slogan sans tiret"])
    func slogansAreNotSongs(text: String) {
        #expect(TrackText.track(streamText: text, station: text.hasPrefix("RFM") ? "RFM" : "Radio Test") == nil)
    }

    @Test func streamTextIsRead() {
        let track = TrackText.track(streamText: "AC/DC - Titre - Live", station: "Radio Test")
        #expect(track?.artist == "AC/DC")
        #expect(track?.title == "Titre - Live")
    }
}

struct TrackLookupTests {
    private static let photo = "https://cdn-images.dzcdn.net/images/artist/abc/250x250-000000-80-0-0.jpg"

    private func lookup(_ artist: String, _ title: String = "Titre", version: String = "", artists: String = "", requests: Requests = Requests()) -> TrackLookup {
        TrackLookup { request in
            requests.add(request)
            return switch request.url!.path() {
            case "/search/track": reply(#"{"data":[{"title":"\#(title)","title_short":"\#(title)","title_version":"\#(version)","duration":215,"artist":{"name":"\#(artist)","picture_medium":"\#(Self.photo)"},"album":{"title":"Album","cover_medium":"https://autre.test/x.jpg"}}]}"#, request)
            case "/search/artist": reply(#"{"data":[\#(artists)]}"#, request)
            default: reply(#"{"results":[{"artistName":"\#(artist)","trackName":"\#(title)","collectionName":"Autre","releaseDate":"1986-05-01T07:00:00Z","artworkUrl100":"https://is1-ssl.mzstatic.com/a/100x100bb.jpg","trackTimeMillis":214000}]}"#, request)
            }
        }
    }

    @Test func sameArtistAndTitle() async {
        let requests = Requests()
        let details = await lookup("Élève & Co", "Titre (Remastered 2011)", requests: requests).details(artist: "THE ELEVE AND CO", title: "TITRE")
        #expect(details.artistImage?.absoluteString == Self.photo)
        #expect(details.album == "Album" && details.year == 1986 && details.duration == 215)
        // Hôte inconnu refusé, remplacé par la pochette d'Apple.
        #expect(details.cover?.host() == "is1-ssl.mzstatic.com")
        #expect(Set(requests.all.compactMap { $0.url?.host() }) == ["api.deezer.com", "itunes.apple.com"])
    }

    @Test func doubtGivesNothing() async {
        for (artist, title) in [("Artiste Tribute", "Titre"), ("Artiste", "Autre titre"), ("Artiste", "Titre (Live)")] {
            let details = await lookup(artist, title).details(artist: "Artiste", title: "Titre")
            #expect(details == TrackDetails())
        }
    }

    @Test func onlySpacesInTheTitleAreIgnored() {
        for (found, wanted) in [("Rockit", "ROCK IT"), ("Rock It", "Rockit"), ("Rockit (Live)", "ROCK IT (LIVE)")] {
            #expect(TrackLookup.matches("Artiste", found, "ARTISTE", wanted), "\(found)")
        }
        for (artist, found, wanted) in [("Artiste", "Rockit (Live)", "ROCK IT"), ("Artiste", "Rock It - Remix", "ROCKIT"), ("Artiste", "Rock It [Karaoke]", "Rockit"),
                                        ("Artiste", "Rock Live", "Rocklive"), ("Artiste", "Rockit 2", "ROCK IT"), ("Art Iste", "Rockit", "ROCK IT"), ("Autre", "Rockit", "ROCK IT")] {
            #expect(!TrackLookup.matches(artist, found, "Artiste", wanted), "\(artist) \(found)")
        }
    }

    /// Recherche exacte, puis libre seulement si elle ne trouve rien ; une panne n'est pas suivie d'une seconde attente.
    @Test(arguments: [("Rockit", false, 2, true), ("Rockit", true, 1, true), ("Rockit (Live)", false, 2, false), ("panne", false, 1, false)])
    func secondSearchOnlyWithoutMatch(found: String, isExact: Bool, count: Int, isConfirmed: Bool) async {
        let requests = Requests()
        let lookup = TrackLookup { request in
            guard request.url!.path() == "/search/track" else { return reply(#"{"data":[],"results":[]}"#, request) }
            requests.add(request)
            if found == "panne" { throw URLError(.timedOut) }
            if !isExact, requests.all.count == 1 { return reply(#"{"data":[]}"#, request) }
            return reply(#"{"data":[{"title":"\#(found)","artist":{"name":"Artiste"},"album":{"title":"Album","cover_medium":"\#(Self.photo)"}}]}"#, request)
        }
        let details = await lookup.details(artist: "Artiste", title: "ROCK IT")
        #expect(details.isConfirmed == isConfirmed && (details.cover != nil) == isConfirmed)
        let queries = requests.all.compactMap { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value }
        #expect(queries.count == count && queries.last == (count == 2 ? "Artiste ROCK IT" : #"artist:"artiste" track:"rock it""#))
    }

    @Test func homonymsHaveNoPhoto() async {
        func artist(_ fans: Int) -> String { #"{"name":"Artiste","picture_medium":"\#(Self.photo)","nb_fan":\#(fans)}"# }
        #expect(await lookup("X", artists: artist(900) + "," + artist(500)).details(artist: "Artiste", title: "Titre").artistImage == nil)
        #expect(await lookup("X", artists: artist(90_000) + "," + artist(5)).details(artist: "Artiste", title: "Titre").artistImage != nil)
    }
}

struct ListenTrackerTests {
    private func track(_ title: String = "Titre", _ duration: TimeInterval? = 200, start: Date? = nil) -> Track {
        Track(artist: "Artiste", title: title, duration: duration, startedAt: start, origin: .station)
    }

    /// Avance de 10 s en 10 s et garde les envois.
    private func listen(_ tracker: inout ListenTracker, _ track: Track?, from: Int, to: Int, isPlaying: Bool = true) -> [Scrobble] {
        stride(from: from, through: to, by: 10).flatMap { second in
            tracker.update(track: track, isPlaying: isPlaying, now: t0.addingTimeInterval(Double(second))).compactMap {
                if case .completed(let scrobble) = $0 { scrobble } else { nil }
            }
        }
    }

    @Test func halfOfTheSongOnce() {
        var tracker = ListenTracker()
        #expect(listen(&tracker, track(), from: 0, to: 90).isEmpty)
        let sent = listen(&tracker, track(), from: 100, to: 200)
        #expect(sent == [Scrobble(artist: "Artiste", title: "Titre", timestamp: 1_800_000_000, duration: 200)])
    }

    @Test func fourMinutesOfALongSong() {
        var tracker = ListenTracker()
        #expect(listen(&tracker, track("Long", 1200), from: 0, to: 230).isEmpty)
        #expect(listen(&tracker, track("Long", 1200), from: 240, to: 240).count == 1)
    }

    @Test func shortSongsNeverCount() {
        var tracker = ListenTracker()
        #expect(listen(&tracker, track("Court", 30), from: 0, to: 60).isEmpty)
    }

    /// Commencé à l'antenne depuis longtemps : seul le temps entendu compte.
    @Test func songJoinedLate() {
        var tracker = ListenTracker()
        let late = track(start: t0.addingTimeInterval(-120))
        #expect(listen(&tracker, late, from: 0, to: 80).isEmpty)
        #expect(listen(&tracker, track("Suivant"), from: 90, to: 90).isEmpty)
    }

    @Test func pauseAndSleepAreNotCounted() {
        var tracker = ListenTracker()
        #expect(listen(&tracker, track(), from: 0, to: 60).isEmpty)
        #expect(listen(&tracker, nil, from: 70, to: 300, isPlaying: false).isEmpty)
        // 70 s entendues, puis Mac en veille pendant 10 minutes.
        #expect(listen(&tracker, track(), from: 310, to: 320).isEmpty)
        #expect(listen(&tracker, track(), from: 920, to: 930).isEmpty)
        #expect(listen(&tracker, track(), from: 940, to: 950).count == 1)
    }

    @Test func unknownDuration() {
        var tracker = ListenTracker()
        // Pris en cours : 4 minutes exigées.
        #expect(listen(&tracker, track("A", nil), from: 0, to: 200).isEmpty)
        // Entendu du début à la fin, avec un slogan au milieu.
        #expect(listen(&tracker, track("B", nil), from: 210, to: 310).isEmpty)
        #expect(listen(&tracker, nil, from: 320, to: 320).isEmpty)
        #expect(listen(&tracker, track("C", nil), from: 330, to: 330).map(\.title) == ["B"])
        #expect(listen(&tracker, track("C", nil), from: 340, to: 570).map(\.title) == ["C"])
    }
}

@MainActor
final class FakePlayer: StreamPlayer {
    var state = PlayerState.stopped { didSet { onChange() } }
    var volume = 50
    var onChange: () -> Void = {}
    var onText: (String) -> Void = { _ in }
    private(set) var streams: [URL] = []
    func play(_ stream: URL) { streams.append(stream); state = .playing }
    func stop() { state = .stopped }
}

@MainActor
struct MusicModelTests {
    private let posts = Posts()
    private let player = FakePlayer()

    private final class Clock { var now = t0 }

    private func model(lastfm: LastFMModel? = nil, speakerState: String = "playing", clock: Clock = Clock(), defaults: MemoryDefaults = MemoryDefaults(),
                       send: @escaping HTTPSend = { request in reply("{}", request) }) -> MusicModel {
        let speaker = SpeakerModel(delays: .init(tab: .seconds(60), drawer: .seconds(60), settle: .milliseconds(1))) { [posts] in
            KefClient(host: "enceinte.test", send: FakeSpeaker.send(state: speakerState, onPost: posts.add))
        }
        return MusicModel(favorites: RadioFavorites(defaults: defaults), speaker: speaker, player: player,
                          lastfm: lastfm ?? LastFMTests.model(credentials: nil), defaults: defaults, send: send,
                          tick: .seconds(60), clock: { clock.now })
    }

    private func controls() -> [String] { posts.all.compactMap { $0["value"]?["control"]?.string } }

    @Test func outputsDoNotPlayTogether() async throws {
        let model = model()
        model.play(model.favorites.stations[1])
        #expect(player.streams == [URL(string: "https://stream.rfm.fr/rfm.mp3")!])
        try await Task.sleep(for: .milliseconds(80))
        #expect(controls() == ["stop"])
        #expect(model.active?.station == "RFM")
        // Retour à l'enceinte : le Mac s'arrête.
        model.output = .kef
        model.speaker.setVisibility(.drawer)
        try await Task.sleep(for: .milliseconds(80))
        model.play(RadioStation(title: "Radio Test", airableID: "42"))
        #expect(player.state == .stopped)
        try await Task.sleep(for: .milliseconds(80))
        #expect(controls() == ["stop", "play"])
    }

    @Test func speakerIsLeftAloneWhenItDoesNotPlayOrIfAllowed() async throws {
        let stopped = model(speakerState: "stopped")
        stopped.play(stopped.favorites.stations[0])
        let both = model()
        both.isExclusive = false
        both.play(both.favorites.stations[0])
        try await Task.sleep(for: .milliseconds(80))
        #expect(posts.all.isEmpty)
    }

    @Test func speakerIsNotReadInBackgroundWithoutLastFM() async throws {
        let model = model()
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.speaker.tracked == nil)
        #expect(model.speaker.backgroundInterval(nil) == nil)
        let sending = self.model(lastfm: LastFMTests.model())
        #expect(sending.speaker.backgroundInterval(nil) == .seconds(300))
        try await Task.sleep(for: .milliseconds(80))
        #expect(sending.speaker.backgroundInterval(sending.speaker.tracked) == .seconds(15))
        sending.lastfm.sendsKef = false
        #expect(sending.speaker.backgroundInterval(nil) == nil)
        #expect(posts.all.isEmpty)
    }

    /// Disque de la barre : 15 s si l'enceinte joue, 60 s sinon, combiné au plus court avec Last.fm.
    @Test func discFollowsTheSpeakerMoreClosely() async throws {
        let defaults = MemoryDefaults()
        defaults.set("enceinte.test", forKey: KefClient.hostKey)
        let model = model(defaults: defaults)
        model.showsDisc = true
        #expect(model.speaker.backgroundInterval(nil) == .seconds(60))
        for _ in 0..<100 where model.speaker.tracked == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.speaker.backgroundInterval(model.speaker.tracked) == .seconds(15))
        #expect(model.active?.station == "Radio Test")
        let sending = self.model(lastfm: LastFMTests.model(), defaults: defaults)
        #expect(sending.speaker.backgroundInterval(nil) == .seconds(300))
        sending.showsDisc = true
        #expect(sending.speaker.backgroundInterval(nil) == .seconds(60))
        model.showsDisc = false
        #expect(model.speaker.backgroundInterval(nil) == nil)
        #expect(posts.all.isEmpty)
    }

    /// Sans enceinte connue, le disque n'interroge pas l'adresse par défaut.
    @Test func discIgnoresASpeakerNeverUsedHere() async throws {
        let defaults = MemoryDefaults()
        let never = model(defaults: defaults)
        never.showsDisc = true
        #expect(never.speaker.backgroundInterval(nil) == nil)
        try await Task.sleep(for: .milliseconds(80))
        #expect(never.speaker.tracked == nil && defaults.object(forKey: MusicModel.speakerSeenKey) == nil)
        // Adresse vide ou faite d'espaces : comme absente.
        defaults.set("  ", forKey: KefClient.hostKey)
        #expect(never.speaker.backgroundInterval(nil) == nil)
        defaults.set("enceinte.test", forKey: KefClient.hostKey)
        #expect(never.speaker.backgroundInterval(nil) == .seconds(60))
        defaults.removeObject(forKey: KefClient.hostKey)
        #expect(never.speaker.backgroundInterval(nil) == nil)
        // Languette ouverte : l'enceinte répond, le suivi continue ensuite repliée, même après une relance.
        never.speaker.setVisibility(.tab)
        try await wait { never.speaker.tracked != nil }
        #expect(defaults.object(forKey: MusicModel.speakerSeenKey) as? Bool == true)
        never.speaker.setVisibility(.hidden)
        #expect(never.speaker.backgroundInterval(nil) == .seconds(60))
        let relaunched = model(defaults: defaults)
        relaunched.showsDisc = true
        #expect(relaunched.speaker.backgroundInterval(nil) == .seconds(60))
        #expect(posts.all.isEmpty)
    }

    private static func png(side: Int) -> Data {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])!
    }

    /// Radio fictive dont le texte du flux donne le morceau. Photo : 10 px ; pochette du titre « Un » : 20 px, lente ; de « Deux » : 30 px.
    /// « Trois » n'a pas de pochette ; celle de « Quatre » est introuvable.
    private func coverModel(_ requests: Requests, hasPhoto: Bool = true) -> MusicModel {
        let images = ["/photo.jpg": Self.png(side: 10), "/Un.jpg": Self.png(side: 20), "/Deux.jpg": Self.png(side: 30)]
        let model = model(speakerState: "stopped") { request in
            let url = request.url!
            if let image = images[url.path()] {
                requests.add(request)
                if url.path() == "/Un.jpg" { try await Task.sleep(for: .milliseconds(250)) }
                return (image, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if url.path() == "/Quatre.jpg" { throw URLError(.fileDoesNotExist) }
            guard url.path() == "/search/track" else { return reply(#"{"data":[],"results":[]}"#, request) }
            let query = url.query()!.lowercased()
            let title = ["Deux", "Trois", "Quatre"].first { query.contains($0.lowercased()) } ?? "Un"
            let photo = hasPhoto ? #","picture_medium":"https://cdn-images.dzcdn.net/photo.jpg""# : ""
            let cover = title == "Trois" ? "" : #","cover_medium":"https://cdn-images.dzcdn.net/\#(title).jpg""#
            return reply(#"{"data":[{"title":"\#(title)","duration":200,"artist":{"name":"Artiste"\#(photo)},"album":{"title":"Album"\#(cover)}}]}"#, request)
        }
        model.play(RadioStation(title: "Radio Test", browserID: "x", stream: URL(string: "https://flux.test/a")!))
        return model
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func coverComesAfterThePhotoWithoutDelayingIt() async throws {
        let requests = Requests()
        let model = coverModel(requests)
        player.onText("Artiste - Un")
        try await wait { model.active?.image != nil }
        // Titre et photo d'artiste d'abord ; la pochette, lente, arrive ensuite sans remplacer la photo.
        #expect(model.active?.title == "Un" && model.active?.image?.size.width == 10 && model.active?.cover == nil)
        try await wait { model.active?.cover != nil }
        #expect(model.active?.cover?.size.width == 20 && model.active?.image?.size.width == 10)
        #expect(requests.all.compactMap { $0.url?.path() } == ["/photo.jpg", "/Un.jpg"])
    }

    /// Pochette absente ou en erreur : la photo la remplace sur le disque. Sans photo non plus, le disque reste neutre.
    @Test(arguments: ["Trois", "Quatre"]) func photoReplacesAMissingCover(title: String) async throws {
        let model = coverModel(Requests())
        player.onText("Artiste - \(title)")
        try await wait { model.active?.cover != nil }
        #expect(model.active?.cover?.size.width == 10 && model.active?.cover === model.active?.image)
        let bare = coverModel(Requests(), hasPhoto: false)
        player.onText("Artiste - \(title)")
        try await wait { bare.active?.details != nil }
        try await Task.sleep(for: .milliseconds(50))
        #expect(bare.active?.cover == nil)
    }

    @Test func coverOfThePreviousSongIsIgnored() async throws {
        let model = coverModel(Requests())
        player.onText("Artiste - Un")
        try await wait { model.active?.image != nil }
        player.onText("Artiste - Deux")
        try await wait { model.active?.cover != nil }
        try await Task.sleep(for: .milliseconds(350))
        #expect(model.active?.title == "Deux" && model.active?.cover?.size.width == 30)
    }

    @Test func sameAddressIsRequestedOnce() async throws {
        let requests = Requests()
        let model = coverModel(requests, hasPhoto: false)
        player.onText("Artiste - Deux")
        try await wait { model.active?.cover != nil }
        #expect(model.active?.image === model.active?.cover)
        #expect(requests.all.count == 1)
    }

    /// De la radio du Mac jusqu'à Last.fm, contre des services simulés.
    @Test func songIsShownThenScrobbled() async throws {
        let start = Int(t0.timeIntervalSince1970)
        let clock = Clock()
        let sent = Requests()
        let lastfm = LastFMTests.model(send: { request in
            sent.add(request)
            return reply(#"{"scrobbles":{},"nowplaying":{}}"#, request)
        })
        let model = model(lastfm: lastfm, speakerState: "stopped", clock: clock) { request in
            switch request.url!.host() {
            case "core-search.radioplayer.cloud": reply(radioplayer(song("ARTISTE", "TITRE", start: start, stop: start + 120)), request)
            case "itunes.apple.com": reply(#"{"results":[{"artistName":"Artiste","trackName":"Titre","collectionName":"Album","releaseDate":"1986-01-01"}]}"#, request)
            default: reply(#"{"data":[]}"#, request)
            }
        }
        model.play(model.favorites.stations[0])
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.active?.artist == "Artiste" && model.active?.title == "Titre" && model.active?.details?.year == 1986)
        #expect(sent.all.map(LastFMTests.method) == ["track.updateNowPlaying"])
        for _ in 0..<7 {
            clock.now += 10
            await model.update()
        }
        try await Task.sleep(for: .milliseconds(80))
        #expect(sent.all.map(LastFMTests.method) == ["track.updateNowPlaying", "track.scrobble"])
        player.stop()
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.active == nil)
    }

    @Test func badgeIsShortened() {
        let track = Track(artist: "Artiste au nom long", title: "Titre encore plus long", origin: .station)
        #expect(MenuBarLabel.badge(Listening(isPlaying: true, station: "RFM", track: track))?.count == 30)
        #expect(MenuBarLabel.badge(Listening(isPlaying: true, station: "RFM")) == "RFM")
        #expect(Format.initials("The Élan vital") == "TÉ")
    }
}
