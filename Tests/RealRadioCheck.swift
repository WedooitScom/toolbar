import Foundation
import Testing
@testable import ToolbarKit

private let isEnabled = ProcessInfo.processInfo.environment["REAL_RADIO_CHECK"] != nil

/// Vrais flux, volume 0, quelques secondes. Aucun accès à l'enceinte, au Trousseau ni à Last.fm.
@MainActor
@Test(.enabled(if: isEnabled))
func realStreamsPlaySilentlyAndStop() async throws {
    let player = MacPlayer(defaults: MemoryDefaults())
    player.volume = 0
    let titles = StationTitles()
    for (station, source) in RadioCatalog.stations {
        var texts: [String] = []
        player.onText = { texts.append($0) }
        let clock = ContinuousClock(), start = clock.now, cpu = cpuTime()
        player.play(try #require(station.stream))
        while player.state != .playing, start.duration(to: clock.now) < .seconds(25) { try await Task.sleep(for: .milliseconds(100)) }
        #expect(player.state == .playing)
        let delay = start.duration(to: clock.now)
        try await Task.sleep(for: .seconds(6))
        player.stop()
        try await Task.sleep(for: .seconds(3))
        let track = await titles.current(source)
        let details = if let track { await TrackLookup().details(artist: track.artist, title: track.title) } else { TrackDetails() }
        print("RADIO \(station.title) | départ \(delay) | texte \(texts.count) | CPU \(cpuTime() - cpu) s"
              + " | titre \(track != nil) durée \(track?.duration ?? 0) | confirmé \(details.isConfirmed) photo \(details.artistImage != nil) année \(details.year ?? 0)")
    }
}

/// Flux silencieux servi en local, coupé par le serveur : voir README.
@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["LOCAL_STREAM"] != nil))
func localStreamReconnects() async throws {
    let player = MacPlayer(defaults: MemoryDefaults())
    player.volume = 0
    var texts: [String] = [], states: [PlayerState] = []
    player.onText = { texts.append($0) }
    player.onChange = { states.append(player.state) }
    player.play(URL(string: ProcessInfo.processInfo.environment["LOCAL_STREAM"]!)!)
    try await Task.sleep(for: .seconds(25))
    print("LOCAL \(states) | textes \(Set(texts))")
    #expect(player.state == .playing)
    player.stop()
    print("LOCAL arrêt \(Int(Date.now.timeIntervalSince1970))")
    try await Task.sleep(for: .seconds(5))
}

/// Port refusé : le lecteur réessaie, puis l'arrêt annule tout.
@MainActor
@Test func unreachableStreamKeepsTryingUntilStopped() async throws {
    let player = MacPlayer(defaults: MemoryDefaults())
    player.volume = 0
    player.play(URL(string: "https://127.0.0.1:9/flux.mp3")!)
    try await Task.sleep(for: .milliseconds(500))
    #expect(player.state == .connecting)
    player.stop()
    try await Task.sleep(for: .milliseconds(1500))
    #expect(player.state == .stopped)
}

private func cpuTime() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
}
