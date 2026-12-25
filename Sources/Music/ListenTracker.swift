import Foundation

/// Écoute à envoyer à Last.fm.
struct Scrobble: Codable, Equatable, Sendable {
    var artist: String
    var title: String
    var album: String?
    /// Début de l'écoute, en secondes depuis 1970.
    var timestamp: Int
    var duration: Int?
}

/// Mesure le temps réellement écouté d'une sortie audio et applique les règles de Last.fm :
/// plus de 30 s, et la moitié du morceau ou 4 minutes.
struct ListenTracker {
    enum Event: Equatable {
        case started(Track)
        case completed(Scrobble)
    }

    static let maximumWait: TimeInterval = 4 * 60
    /// Durée inconnue : écoute minimale quand le début et la fin ont été constatés.
    static let minimumWhole: TimeInterval = 90
    /// Au-delà, le Mac dormait ou le suivi était arrêté : ce temps n'est pas compté.
    static let maximumGap: TimeInterval = 40
    /// Après une pause plus longue, le même morceau est une nouvelle écoute.
    static let maximumPause: TimeInterval = 30 * 60

    private struct Play {
        var track: Track
        var firstHeard: Date
        var lastHeard: Date
        var heardFromStart: Bool
        var listened: TimeInterval = 0
        /// Suivi sans arrêt ni trou : un changement de morceau en marque alors la vraie fin.
        var isUnbroken = true
        var isSent = false
    }

    private var play: Play?
    private var last: (date: Date, isPlaying: Bool, isHeard: Bool)?

    /// `track` est nil si rien d'identifié n'est à l'antenne.
    mutating func update(track: Track?, isPlaying: Bool, now: Date) -> [Event] {
        var events: [Event] = []
        let gap = last.map { now.timeIntervalSince($0.date) } ?? .infinity
        let isContinuous = last?.isPlaying == true && (0...Self.maximumGap).contains(gap)
        if isContinuous, last?.isHeard == true { play?.listened += gap }
        last = (now, isPlaying, isPlaying && track != nil)
        if !isContinuous || !isPlaying { play?.isUnbroken = false }
        if let play, now.timeIntervalSince(play.lastHeard) > Self.maximumPause { self.play = nil }

        if isPlaying, let track {
            if let current = play, current.track.isSamePlay(as: track) {
                play?.track = track
                play?.lastHeard = now
            } else {
                let sawChange = play?.isUnbroken == true
                if sawChange, let ended = finished(wholeTrack: true) { events.append(.completed(ended)) }
                play = Play(track: track, firstHeard: now, lastHeard: now, heardFromStart: sawChange)
                events.append(.started(track))
            }
        }
        if let done = finished(wholeTrack: false) {
            play?.isSent = true
            events.append(.completed(done))
        }
        return events
    }

    private func finished(wholeTrack: Bool) -> Scrobble? {
        guard let play, !play.isSent else { return nil }
        let isEnough = if let duration = play.track.duration {
            duration > 30 && play.listened >= min(duration / 2, Self.maximumWait)
        } else {
            play.listened >= Self.maximumWait || (wholeTrack && play.heardFromStart && play.listened >= Self.minimumWhole)
        }
        guard isEnough else { return nil }
        return Scrobble(artist: play.track.artist, title: play.track.title, album: play.track.album,
                        timestamp: Int(play.firstHeard.timeIntervalSince1970), duration: play.track.duration.map { Int($0) })
    }
}
