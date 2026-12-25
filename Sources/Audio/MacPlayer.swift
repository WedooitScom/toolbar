import AVFoundation
import Observation

enum PlayerState: Equatable, Sendable {
    case stopped, connecting, playing
    case failed(String)

    var isActive: Bool { self == .playing || self == .connecting }
}

/// Lecteur de flux ; remplacé par un lecteur factice dans les tests.
@MainActor
protocol StreamPlayer: AnyObject {
    var state: PlayerState { get }
    /// De 0 à 100, indépendant du volume du Mac.
    var volume: Int { get set }
    var onChange: () -> Void { get set }
    /// Texte « StreamTitle » du flux.
    var onText: (String) -> Void { get set }
    func play(_ stream: URL)
    func stop()
}

@MainActor @Observable
final class MacPlayer: StreamPlayer {
    private static let volumeKey = "macVolume"
    private static let retryDelays: [Duration] = [.seconds(1), .seconds(3), .seconds(8), .seconds(15), .seconds(30), .seconds(60)]
    private static let stallLimit = Duration.seconds(15)

    private(set) var state = PlayerState.stopped { didSet { if state != oldValue { onChange() } } }
    var volume: Int {
        didSet {
            player.volume = Float(volume) / 100
            defaults.set(volume, forKey: Self.volumeKey)
        }
    }

    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored var onText: (String) -> Void = { _ in }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let reader = StreamTextReader()
    @ObservationIgnored private var stream: URL?
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var playingSince: ContinuousClock.Instant?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var failureObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var stallTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        volume = min(max(defaults.object(forKey: Self.volumeKey) as? Int ?? 50, 0), 100)
        player.volume = Float(volume) / 100
        reader.onText = { [weak self] in self?.onText($0) }
        observers = [player.observe(\.timeControlStatus) { [weak self] _, _ in Task { @MainActor in self?.statusChanged() } }]
    }

    func play(_ stream: URL) {
        stop()
        self.stream = stream
        state = .connecting
        load(stream)
    }

    /// Retire le flux du lecteur : la connexion se ferme, rien ne continue en silence.
    func stop() {
        stream = nil
        attempt = 0
        unload()
        state = .stopped
    }

    private func load(_ stream: URL) {
        let item = AVPlayerItem(url: stream)
        item.add(reader.output)
        observers.append(item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in self?.reconnect(after: item) }
        })
        // Coupure, ou fin annoncée d'un flux qui n'en a pas.
        failureObserver = NotificationCenter.default.addObserver(forName: nil, object: item, queue: .main) { [weak self] note in
            guard [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification].contains(note.name) else { return }
            MainActor.assumeIsolated { self?.reconnect(after: self?.player.currentItem) }
        }
        player.replaceCurrentItem(with: item)
        player.play()
        watchStall()
    }

    private func unload() {
        retryTask?.cancel()
        stallTask?.cancel()
        (retryTask, stallTask) = (nil, nil)
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        failureObserver = nil
        observers.removeLast(observers.count - 1)
        player.pause()
        player.currentItem?.remove(reader.output)
        player.currentItem?.asset.cancelLoading()
        player.replaceCurrentItem(with: nil)
        playingSince = nil
    }

    private func statusChanged() {
        guard stream != nil, player.currentItem != nil else { return }
        switch player.timeControlStatus {
        case .playing:
            stallTask?.cancel()
            stallTask = nil
            if playingSince == nil { playingSince = .now }
            state = .playing
        default:
            if state == .playing { state = .connecting }
            watchStall()
        }
    }

    /// Un flux muet trop longtemps est rouvert, par exemple au réveil du Mac.
    private func watchStall() {
        guard stallTask == nil else { return }
        stallTask = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.stallLimit)) != nil else { return }
            self?.reconnect(after: self?.player.currentItem)
        }
    }

    private func reconnect(after item: AVPlayerItem?) {
        guard let stream, item === player.currentItem, retryTask == nil else { return }
        // Les essais ne repartent de zéro qu'après une lecture durable.
        if let playingSince, playingSince.duration(to: .now) > .seconds(30) { attempt = 0 }
        unload()
        guard attempt < Self.retryDelays.count else {
            self.stream = nil
            state = .failed(String(localized: "Flux injoignable. Vérifiez la connexion ou choisissez une autre radio."))
            return
        }
        state = .connecting
        let delay = Self.retryDelays[attempt]
        attempt += 1
        retryTask = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            self?.retryTask = nil
            self?.load(stream)
        }
    }
}

/// Lit les métadonnées ICY du flux.
@MainActor
private final class StreamTextReader: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    let output = AVPlayerItemMetadataOutput(identifiers: [AVMetadataIdentifier.icyMetadataStreamTitle.rawValue])
    var onText: (String) -> Void = { _ in }

    override init() {
        super.init()
        output.setDelegate(self, queue: .main)
    }

    nonisolated func metadataOutput(_ output: AVPlayerItemMetadataOutput, didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                                    from track: AVPlayerItemTrack?) {
        // Immuable et lu une seule fois, sur le fil principal.
        guard let last = groups.last?.items.last else { return }
        nonisolated(unsafe) let item = last
        Task { @MainActor in
            if let text = try? await item.load(.stringValue) { onText(text) }
        }
    }
}
