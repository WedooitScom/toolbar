import AppKit
import MediaPlayer

/// Touches média et centre de contrôle, pour le lecteur du Mac seulement.
@MainActor
final class MediaCenter {
    private let music: MusicModel

    init(music: MusicModel) {
        self.music = music
        let commands = MPRemoteCommandCenter.shared()
        func handle(_ command: MPRemoteCommand, _ action: @escaping @MainActor (MusicModel) -> Void) {
            command.addTarget { [weak music] _ in
                MainActor.assumeIsolated {
                    guard let music else { return .commandFailed }
                    action(music)
                    return .success
                }
            }
        }
        handle(commands.togglePlayPauseCommand) { $0.toggleMac() }
        handle(commands.playCommand) { if !$0.player.state.isActive { $0.toggleMac() } }
        handle(commands.pauseCommand) { $0.player.stop() }
        handle(commands.stopCommand) { $0.player.stop() }
        for command in [commands.nextTrackCommand, commands.previousTrackCommand] { command.isEnabled = false }
        music.onMacChange = { [weak self] in self?.update() }
    }

    private func update() {
        let center = MPNowPlayingInfoCenter.default()
        let listening = music.mac
        guard listening.isPlaying else {
            // L'information reste un instant pour que la touche lecture relance la radio.
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [MPNowPlayingInfoPropertyIsLiveStream: true, MPNowPlayingInfoPropertyPlaybackRate: 1.0]
        info[MPMediaItemPropertyTitle] = listening.title ?? listening.station
        info[MPMediaItemPropertyArtist] = listening.artist
        info[MPMediaItemPropertyAlbumTitle] = listening.details?.album
        if let image = listening.image { info[MPMediaItemPropertyArtwork] = Self.artwork(image) }
        center.nowPlayingInfo = info
        center.playbackState = .playing
    }

    /// Appelée par le système hors du fil principal.
    private nonisolated static func artwork(_ image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
