import AppKit
import Observation

enum MusicOutput: String, CaseIterable, Sendable {
    case mac, kef

    var title: String { self == .mac ? String(localized: "Ce Mac") : "KEF" }
}

/// Ce qu'une sortie fait entendre.
struct Listening: Equatable {
    var isPlaying = false
    /// Nom de la radio, ou nil pour un morceau à la demande.
    var station: String?
    var track: Track?
    var details: TrackDetails?
    var image: NSImage?
    /// Pour le disque de la barre : pochette, sinon photo de l'artiste. nil tant que la pochette n'est pas écartée.
    var cover: NSImage?

    /// Orthographe du catalogue si le morceau y a été retrouvé, sinon celle de la source.
    var title: String? { track.map { details?.title ?? $0.title } }
    var artist: String? { track.map { details?.artist ?? $0.artist } }
}

/// Réunit les deux sorties : radios, titres, photos et envois à Last.fm.
@MainActor @Observable
final class MusicModel {
    private static let outputKey = "musicOutput"
    static let exclusiveKey = "musicExclusive"
    static let badgeKey = "musicBadge"
    /// Une enceinte a déjà répondu sur ce Mac. Propre à chaque Mac.
    static let speakerSeenKey = "kefSeen"

    let favorites: RadioFavorites
    let speaker: SpeakerModel
    let player: any StreamPlayer
    let lastfm: LastFMModel
    var output: MusicOutput {
        didSet {
            defaults.set(output.rawValue, forKey: Self.outputKey)
            onOutputChange()
        }
    }
    /// Lancer une sortie arrête l'autre.
    var isExclusive: Bool { didSet { defaults.set(isExclusive, forKey: Self.exclusiveKey) } }
    var showsBadge: Bool { didSet { defaults.set(showsBadge, forKey: Self.badgeKey); speaker.restartPolling() } }
    /// Disque de la barre à l'écran : l'enceinte est alors suivie de plus près.
    @ObservationIgnored var showsDisc = false { didSet { if showsDisc != oldValue { speaker.restartPolling() } } }
    private(set) var mac = Listening() { didSet { if mac != oldValue { onMacChange() } } }
    private(set) var kef = Listening()
    private(set) var macStation: RadioStation?

    @ObservationIgnored var onMacChange: () -> Void = {}
    @ObservationIgnored var onOutputChange: () -> Void = {}
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let titles: StationTitles
    @ObservationIgnored private let lookup: TrackLookup
    @ObservationIgnored private let loadImage: HTTPSend
    @ObservationIgnored private let tick: Duration
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var isUpdating = false
    @ObservationIgnored private var needsUpdate = false
    @ObservationIgnored private var streamText: String?
    @ObservationIgnored private var trackers: [MusicOutput: ListenTracker] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lookups: [MusicOutput: Task<Void, Never>] = [:]
    @ObservationIgnored private var knownDetails: [String: TrackDetails] = [:]
    @ObservationIgnored private let images = NSCache<NSURL, NSImage>()

    init(favorites: RadioFavorites, speaker: SpeakerModel, player: any StreamPlayer, lastfm: LastFMModel, defaults: UserDefaults = .standard,
         send: @escaping HTTPSend = HTTP.send, tick: Duration = .seconds(10),
         clock: @escaping () -> Date = { .now }) {
        (self.favorites, self.speaker, self.player, self.lastfm, self.defaults) = (favorites, speaker, player, lastfm, defaults)
        (titles, lookup, loadImage, self.tick) = (StationTitles(send: send), TrackLookup(send: send), send, tick)
        self.clock = clock
        output = defaults.string(forKey: Self.outputKey).flatMap(MusicOutput.init) ?? .mac
        isExclusive = defaults.object(forKey: Self.exclusiveKey) as? Bool ?? true
        showsBadge = defaults.object(forKey: Self.badgeKey) as? Bool ?? true
        images.countLimit = 40
        player.onChange = { [weak self] in self?.playbackChanged() }
        player.onText = { [weak self] in self?.streamTextChanged($0) }
        speaker.onRead = { [weak self] in self?.speakerRead() }
        speaker.backgroundInterval = { [weak self] in self?.speakerInterval($0) }
        lastfm.onChange = { [weak self] in self?.speaker.restartPolling() }
        speaker.restartPolling()
    }

    /// Sortie à montrer dans la pastille et la barre de menus.
    var active: Listening? { mac.isPlaying ? mac : kef.isPlaying ? kef : nil }
    var shown: Listening { output == .mac ? mac : kef }

    private func speakerRead() {
        if speaker.tracked != nil, !hasSeenSpeaker { defaults.set(true, forKey: Self.speakerSeenKey) }
        playbackChanged()
    }

    private var hasSeenSpeaker: Bool { defaults.object(forKey: Self.speakerSeenKey) as? Bool ?? false }

    /// Adresse saisie ou enceinte déjà vue. Sinon le disque n'interroge pas l'adresse par défaut : sur un Mac sans enceinte,
    /// macOS demanderait l'accès au réseau local pour rien.
    private var usesSpeaker: Bool {
        hasSeenSpeaker || !(defaults.string(forKey: KefClient.hostKey) ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Languette repliée, le plus court de deux besoins. Disque de la barre, si une enceinte est utilisée ici : 15 s si elle joue, 60 s sinon.
    /// Last.fm : 15 s si elle joue et que ses écoutes sont envoyées, beaucoup plus rarement sinon.
    private func speakerInterval(_ status: KefStatus?) -> Duration? {
        let isPlaying = status?.nowPlaying.playback == .playing
        let disc: Duration? = showsDisc && usesSpeaker ? .seconds(isPlaying ? 15 : 60) : nil
        let other: Duration? = if lastfm.sends(.kef) { .seconds(isPlaying ? 15 : 300) } else { isPlaying && showsBadge ? .seconds(120) : nil }
        return [disc, other].compactMap(\.self).min()
    }

    // MARK: - Commandes

    func canPlay(_ station: RadioStation) -> Bool { output == .mac ? station.stream != nil : station.airableID != nil }

    func play(_ station: RadioStation) {
        guard canPlay(station) else { return }
        switch output {
        case .mac: playOnMac(station)
        case .kef:
            if isExclusive { player.stop() }
            speaker.play(station)
        }
    }

    private func playOnMac(_ station: RadioStation) {
        guard let stream = station.stream else { return }
        if isExclusive { speaker.stopPlayback() }
        streamText = nil
        macStation = station
        player.play(stream)
    }

    /// Lecture ou arrêt sur le Mac ; un direct ne se met pas en pause.
    func toggleMac() {
        if player.state.isActive { player.stop() } else if let station = macStation ?? favorites.stations.first(where: { $0.stream != nil }) {
            playOnMac(station)
        }
    }

    func toggleSpeaker() {
        if isExclusive, speaker.status?.nowPlaying.playback != .playing { player.stop() }
        speaker.togglePlayback()
    }

    // MARK: - Suivi

    private func streamTextChanged(_ text: String) {
        streamText = text
        playbackChanged()
    }

    private func playbackChanged() {
        setNeedsUpdate()
        guard loop == nil, isAnythingPlaying else { return }
        // Une seule boucle, qui s'arrête avec la musique.
        loop = Task { [weak self, tick] in
            while !Task.isCancelled {
                try? await Task.sleep(for: tick, tolerance: tick / 5)
                guard let self, self.isAnythingPlaying else { break }
                self.setNeedsUpdate()
            }
            self?.loop = nil
        }
    }

    private var isAnythingPlaying: Bool { player.state.isActive || speaker.tracked?.nowPlaying.playback == .playing }

    /// Une mise à jour à la fois, pour que les temps d'écoute restent dans l'ordre.
    private func setNeedsUpdate() {
        needsUpdate = true
        guard !isUpdating else { return }
        isUpdating = true
        Task {
            while needsUpdate {
                needsUpdate = false
                await update()
            }
            isUpdating = false
        }
    }

    func update() async {
        // Affiché sans attendre le service de titres.
        if mac.isPlaying != (player.state == .playing) { mac.isPlaying.toggle() }
        if player.state == .playing, mac.station != macStation?.title {
            mac = Listening(isPlaying: true, station: macStation?.title)
        }
        let macStation = macStation
        let macTrack = player.state == .playing ? await currentMacTrack(clock()) : nil
        if macStation == self.macStation {
            apply(player.state == .playing ? macTrack : nil, station: macStation?.title, isPlaying: player.state == .playing, to: .mac)
        } else {
            needsUpdate = true
        }

        let playing = speaker.tracked?.nowPlaying
        let isPlaying = playing?.playback == .playing
        let station = playing.flatMap(speakerStation)
        let kefTrack = isPlaying ? await currentSpeakerTrack(playing, station, clock()) : nil
        guard playing == speaker.tracked?.nowPlaying else {
            needsUpdate = true
            return
        }
        let name = playing?.isLive == true || station != nil ? station?.title ?? playing?.title : nil
        apply(kefTrack, station: name, isPlaying: isPlaying, to: .kef)
    }

    private func currentMacTrack(_ now: Date) async -> Track? {
        guard let macStation else { return nil }
        if let source = RadioCatalog.titles(for: macStation) { return await titles.current(source, now: now) }
        return streamText.flatMap { TrackText.track(streamText: $0, station: macStation.title) }
    }

    /// Radio jouée par l'enceinte, d'après son identifiant, sinon son nom exact parmi les favoris.
    private func speakerStation(_ playing: NowPlaying) -> RadioStation? {
        if let id = playing.airableID { return RadioCatalog.completed(RadioStation(title: playing.title ?? String(localized: "Radio"), airableID: id)) }
        return playing.isLive ? favorites.stations.first { $0.title == playing.title } : nil
    }

    private func currentSpeakerTrack(_ playing: NowPlaying?, _ station: RadioStation?, _ now: Date) async -> Track? {
        if let station, let source = RadioCatalog.titles(for: station) { return await titles.current(source, now: now) }
        guard let playing, let artist = playing.artist, let title = playing.title, !artist.isEmpty, !title.isEmpty else { return nil }
        // Autre direct : l'enceinte relaie le texte du flux, à confirmer lui aussi.
        if playing.isLive || station != nil { return TrackText.track(streamText: "\(artist) - \(title)", station: station?.title ?? "") }
        return Track(artist: artist, title: title, album: playing.album, duration: playing.duration, origin: .device)
    }

    private func apply(_ track: Track?, station: String?, isPlaying: Bool, to output: MusicOutput) {
        var listening = output == .mac ? mac : kef
        listening.isPlaying = isPlaying
        listening.station = station
        if let track, let old = listening.track, old.isSamePlay(as: track) {
            listening.track = track
        } else if listening.track != track {
            lookups[output]?.cancel()
            lookups[output] = nil
            (listening.track, listening.details, listening.image, listening.cover) = (track, nil, nil, nil)
            if let track { startLookup(track, output) }
        }
        set(listening, output)
        let events = trackers[output, default: ListenTracker()].update(track: confirmed(listening), isPlaying: isPlaying, now: clock())
        for event in events {
            switch event {
            case .started(let track): lastfm.nowPlaying(track, on: output)
            case .completed(let scrobble): lastfm.scrobble(scrobble, on: output)
            }
        }
    }

    private func set(_ listening: Listening, _ output: MusicOutput) {
        if output == .mac { if mac != listening { mac = listening } } else if kef != listening { kef = listening }
    }

    /// Morceau sûr, prêt pour Last.fm : recherche terminée, et catalogue d'accord si la source est un simple texte.
    private func confirmed(_ listening: Listening) -> Track? {
        guard var track = listening.track, let details = listening.details,
              details.isConfirmed || track.origin != .stream else { return nil }
        track.artist = details.artist ?? track.artist
        track.title = details.title ?? track.title
        track.album = track.album ?? details.album
        track.duration = track.duration ?? details.duration
        return track
    }

    private func startLookup(_ track: Track, _ output: MusicOutput) {
        lookups[output] = Task {
            var details = knownDetails[track.key]
            if details == nil { details = await lookup.details(artist: track.artist, title: track.title) }
            guard !Task.isCancelled, let details else { return }
            if knownDetails.count > 300 { knownDetails = [:] }
            knownDetails[track.key] = details
            let address = details.artistImage ?? details.cover
            let image = await image(address)
            guard !Task.isCancelled else { return }
            var listening = output == .mac ? mac : kef
            (listening.details, listening.image) = (details, image)
            if details.cover == address { listening.cover = image }
            set(listening, output)
            setNeedsUpdate()
            // La pochette arrive après, sans retarder le titre ni la photo ; un morceau suivant annule cette tâche.
            guard details.cover != address, let cover = await self.image(details.cover) ?? image, !Task.isCancelled else { return }
            listening = output == .mac ? mac : kef
            listening.cover = cover
            set(listening, output)
        }
    }

    private func image(_ url: URL?) async -> NSImage? {
        guard let url else { return nil }
        if let image = images.object(forKey: url as NSURL) { return image }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        guard let (data, response) = try? await loadImage(request), (response as? HTTPURLResponse)?.statusCode == 200,
              data.count < 3_000_000, let image = NSImage(data: data), image.isValid else { return nil }
        images.setObject(image, forKey: url as NSURL)
        return image
    }
}
