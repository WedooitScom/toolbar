import Foundation
import Observation

/// État de l'enceinte et commandes. Languette repliée, elle n'est suivie que si `backgroundInterval` le demande.
@MainActor @Observable
final class SpeakerModel {
    enum Visibility: Equatable { case hidden, tab, drawer }

    struct Delays {
        var tab = Duration.seconds(30)
        var drawer = Duration.seconds(2)
        var volume = Duration.milliseconds(150)
        /// Temps laissé à l'enceinte pour appliquer une commande avant de relire son état.
        var settle = Duration.milliseconds(1200)
    }

    /// nil tant qu'aucune lecture n'a réussi depuis l'ouverture : les réglages restent alors inactifs.
    private(set) var status: KefStatus?
    /// Dernier état lu, même languette repliée. Sert au suivi des titres, jamais aux réglages.
    private(set) var tracked: KefStatus?
    /// Dernier échec de lecture.
    private(set) var problem: KefError?
    private(set) var radios = KefRadios()
    /// Dernier échec de commande ou de lecture des radios.
    private(set) var notice: String?
    private(set) var startingStation: RadioStation?
    /// Volume demandé mais pas encore relu sur l'enceinte.
    private(set) var pendingVolume: Int?

    /// Délai entre deux lectures languette repliée, selon le dernier état ; nil pour ne pas interroger l'enceinte.
    @ObservationIgnored var backgroundInterval: (KefStatus?) -> Duration? = { _ in nil }
    @ObservationIgnored var onRead: () -> Void = {}
    @ObservationIgnored private let client: () -> KefClient
    @ObservationIgnored private let delays: Delays
    @ObservationIgnored private var visibility = Visibility.hidden
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var volumeTask: Task<Void, Never>?
    @ObservationIgnored private var hasRadios = false

    init(delays: Delays = Delays(), client: @escaping () -> KefClient = { .configured() }) {
        self.delays = delays
        self.client = client
    }

    var volume: Int? { status.map { pendingVolume ?? $0.volume } }

    func setVisibility(_ new: Visibility) {
        guard new != visibility else { return }
        visibility = new
        if new == .hidden {
            // L'état peut changer pendant que rien n'est affiché : il sera relu.
            status = nil
            problem = nil
            notice = nil
            hasRadios = false
        }
        restartPolling()
    }

    /// À appeler aussi quand la réponse de `backgroundInterval` change.
    func restartPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var isFirst = true
            while !Task.isCancelled {
                guard let self, let interval = self.interval else {
                    if self?.tracked != nil { self?.tracked = nil; self?.onRead() }
                    return
                }
                // Déployée, l'état s'affiche tout de suite ; repliée, il vient d'être lu ou peut attendre.
                if !isFirst || self.visibility != .hidden || self.tracked == nil {
                    await self.refresh()
                    if self.visibility == .drawer { await self.loadRadiosOnce() }
                }
                isFirst = false
                guard !Task.isCancelled else { return }
                let next = self.interval ?? interval
                try? await Task.sleep(for: next, tolerance: next / 10)
            }
        }
    }

    private var interval: Duration? {
        switch visibility {
        case .drawer: delays.drawer
        case .tab: delays.tab
        case .hidden: backgroundInterval(tracked)
        }
    }

    func refresh() async {
        do {
            let status = try await client().status()
            guard !Task.isCancelled else { return }
            if tracked != status { tracked = status }
            if visibility != .hidden || pollTask == nil, self.status != status { self.status = status }
            if problem != nil { problem = nil }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            if tracked != nil { tracked = nil }
            status = nil
            problem = error as? KefError ?? .unreadable
        }
        onRead()
    }

    private func loadRadiosOnce() async {
        guard !hasRadios, problem == nil else { return }
        do {
            let radios = try await client().radios()
            guard !Task.isCancelled else { return }
            self.radios = radios
            hasRadios = true
        } catch is CancellationError {
        } catch {
            hasRadios = true
            notice = (error as? KefError)?.message
        }
    }

    // MARK: - Commandes

    func togglePlayback() { run { try await $0.togglePlayback() } }
    /// Fonctionne sans état connu, car le client relit l'enceinte avant d'agir. Absente, il n'y a rien à arrêter.
    func stopPlayback() {
        let client = client()
        Task {
            try? await client.stopPlayback()
            try? await Task.sleep(for: delays.settle)
            if interval != nil { await refresh() }
        }
    }
    func next() { run { try await $0.next() } }
    func previous() { run { try await $0.previous() } }
    func select(_ source: KefSource) { run { try await $0.setSource(source) } }
    func setPower(_ isOn: Bool) { run { try await $0.setPower(isOn) } }

    func toggleMute() {
        guard let status else { return }
        run { try await $0.setMuted(!status.isMuted) }
    }

    func play(_ station: RadioStation) {
        guard let id = station.airableID, status != nil, startingStation == nil else { return }
        startingStation = station
        run { try await $0.play(airableID: id) }
    }

    /// Sans effet tant que le volume réel est inconnu. Pendant un glissement, seule la dernière valeur part.
    func setVolume(_ volume: Int) {
        guard let status else { return }
        let volume = min(max(volume, 0), KefClient.maximumVolume)
        guard volume != pendingVolume ?? status.volume else { return }
        pendingVolume = volume
        volumeTask?.cancel()
        volumeTask = Task {
            guard (try? await Task.sleep(for: delays.volume)) != nil else { return }
            do { try await client().setVolume(volume) } catch { show(error) }
            guard !Task.isCancelled else { return }
            await refresh()
            guard !Task.isCancelled else { return }
            pendingVolume = nil
        }
    }

    private func run(_ command: @escaping @Sendable (KefClient) async throws -> Void) {
        guard status != nil else { return }
        notice = nil
        let client = client()
        Task {
            do { try await command(client) } catch { show(error) }
            try? await Task.sleep(for: delays.settle)
            startingStation = nil
            if interval != nil { await refresh() }
        }
    }

    private func show(_ error: any Error) {
        if let error = error as? KefError { notice = error.message }
    }
}
