import Foundation

/// Ce que l'enceinte dit jouer.
struct NowPlaying: Equatable, Sendable {
    enum Playback: Equatable, Sendable { case playing, paused, stopped }

    var playback: Playback
    /// Titre du morceau, ou nom de la radio.
    var title: String?
    var artist: String?
    var album: String?
    var duration: TimeInterval?
    /// Un direct ne se met pas en pause : il s'arrête.
    var isLive = false
    /// Radio de l'annuaire Airable, si c'en est une.
    var airableID: String?
}
