import Foundation
import Observation

/// Compte Last.fm, réglages d'envoi et file d'attente. Aucune donnée d'écoute n'est écrite dans les logs.
@MainActor @Observable
final class LastFMModel {
    struct Delays {
        var authorizationPoll = Duration.seconds(5)
        var authorizationLimit = 120
        var retries: [Duration] = [.seconds(60), .seconds(300), .seconds(1800)]
    }

    private(set) var credentials: LastFMCredentials?
    private(set) var isConnecting = false
    private(set) var notice: String?
    /// La session a été refusée : les écoutes attendent une reconnexion.
    private(set) var needsReconnection = false
    private(set) var pendingCount = 0
    var isEnabled: Bool { didSet { settingChanged("lastfmEnabled", isEnabled) } }
    var sendsMac: Bool { didSet { settingChanged("lastfmMac", sendsMac) } }
    var sendsKef: Bool { didSet { settingChanged("lastfmKef", sendsKef) } }

    /// Réglage ou connexion modifié : le suivi de l'enceinte en dépend.
    @ObservationIgnored var onChange: () -> Void = {}
    /// Connexion enregistrée ou oubliée ici : la synchronisation la propage.
    @ObservationIgnored var onCredentialsChange: () -> Void = {}
    /// Plusieurs Macs suivent la même KEF : un seul annonce (`nowPlaying: true`) puis envoie l'écoute. Clé : `Track.key`.
    @ObservationIgnored var kefGate: (_ key: String, _ nowPlaying: Bool) -> Bool = { _, _ in true }
    @ObservationIgnored private let client: LastFMClient
    @ObservationIgnored private let store: any LastFMStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let delays: Delays
    @ObservationIgnored private var queue: ScrobbleQueue
    @ObservationIgnored private var recent: [(key: String, output: MusicOutput, start: Int, end: Int)] = []
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    init(client: LastFMClient = LastFMClient(), store: any LastFMStore = KeychainLastFMStore(), queue: ScrobbleQueue = ScrobbleQueue(),
         defaults: UserDefaults = .standard, delays: Delays = Delays()) {
        (self.client, self.store, self.queue, self.defaults, self.delays) = (client, store, queue, defaults, delays)
        func setting(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }
        (isEnabled, sendsMac, sendsKef) = (setting("lastfmEnabled"), setting("lastfmMac"), setting("lastfmKef"))
        do { credentials = try store.load() } catch { notice = error.message }
        pendingCount = queue.items.count
        flush()
    }

    var isConnected: Bool { credentials?.session != nil }

    func sends(_ output: MusicOutput) -> Bool {
        isConnected && isEnabled && (output == .mac ? sendsMac : sendsKef)
    }

    private func settingChanged(_ key: String, _ value: Bool) {
        defaults.set(value, forKey: key)
        onChange()
    }

    // MARK: - Compte

    func configure(key: String, secret: String) {
        // Autre clé : la session précédente ne vaut plus rien.
        let same = credentials?.key == key
        let secret = secret.isEmpty && same ? credentials?.secret ?? "" : secret
        guard !key.isEmpty, !secret.isEmpty else { return }
        save(LastFMCredentials(key: key, secret: secret, session: same ? credentials?.session : nil, user: same ? credentials?.user : nil))
        needsReconnection = false
        flush()
    }

    /// L'utilisateur autorise l'app dans son navigateur ; Last.fm ne prévient pas, il faut redemander la session.
    func connect(open: @escaping (URL) -> Void) {
        guard let credentials, connectTask == nil else { return }
        isConnecting = true
        notice = nil
        connectTask = Task {
            do throws(LastFMError) {
                let token = try await client.token(credentials)
                open(LastFMClient.authorizationURL(key: credentials.key, token: token))
                try await waitForSession(token, credentials)
            } catch {
                if !Task.isCancelled { notice = error.message }
            }
            isConnecting = false
            connectTask = nil
        }
    }

    private func waitForSession(_ token: String, _ credentials: LastFMCredentials) async throws(LastFMError) {
        for _ in 0..<delays.authorizationLimit {
            guard (try? await Task.sleep(for: delays.authorizationPoll)) != nil else { return }
            do {
                let session = try await client.session(token: token, credentials)
                guard !Task.isCancelled else { return }
                if credentials.user != nil, credentials.user != session.user { clearQueue() }
                var new = credentials
                (new.session, new.user) = (session.key, session.user)
                save(new)
                needsReconnection = false
                flush()
                return
            } catch {
                guard error == .notAuthorizedYet || error.isRetryable else { throw error }
            }
        }
        throw .tokenExpired
    }

    func cancelConnection() { connectTask?.cancel() }

    /// Oublie la session et les écoutes en attente ; la clé API reste.
    func disconnect() {
        flushTask?.cancel()
        flushTask = nil
        clearQueue()
        needsReconnection = false
        notice = nil
        if var credentials {
            (credentials.session, credentials.user) = (nil, nil)
            save(credentials)
        }
    }

    private func clearQueue() {
        queue.removeAll()
        pendingCount = 0
    }

    private func save(_ new: LastFMCredentials) {
        do {
            try store.save(new)
            credentials = new
            notice = nil
        } catch {
            notice = error.message
        }
        onChange()
        onCredentialsChange()
    }

    /// Identifiants reçus d'un autre Mac et déjà rangés dans le Trousseau de celui-ci.
    func reloadCredentials() {
        let previous = credentials
        do { credentials = try store.load() } catch { notice = error.message; return }
        guard credentials != previous else { return }
        // Déconnecté ailleurs : les écoutes en attente ici ne partiront plus.
        if credentials?.session == nil || credentials?.user != previous?.user { clearQueue() }
        needsReconnection = false
        notice = nil
        onChange()
        flush()
    }

    // MARK: - Envois

    /// Purement indicatif : un échec n'est pas rejoué.
    func nowPlaying(_ track: Track, on output: MusicOutput) {
        guard sends(output), let credentials, !needsReconnection else { return }
        if output == .kef, !kefGate(track.key, true) { return }
        Task {
            do throws(LastFMError) { try await client.updateNowPlaying(track, credentials) } catch { accountProblem(error) }
        }
    }

    func scrobble(_ scrobble: Scrobble, on output: MusicOutput) {
        guard sends(output) else { return }
        let key = TrackText.normalized(scrobble.artist) + "|" + TrackText.normalized(scrobble.title)
        if output == .kef, !kefGate(key, false) { return }
        let end = scrobble.timestamp + max(scrobble.duration ?? 0, 600)
        recent.removeAll { $0.end < scrobble.timestamp - 3600 }
        // La même diffusion entendue sur l'autre sortie ne compte qu'une fois.
        guard !recent.contains(where: {
            $0.key == key && ($0.output != output ? scrobble.timestamp < $0.end && $0.start < end : $0.start == scrobble.timestamp)
        }) else { return }
        recent.append((key, output, scrobble.timestamp, end))
        queue.append(scrobble)
        pendingCount = queue.items.count
        flush()
    }

    private func flush() {
        guard flushTask == nil, isConnected, !needsReconnection, !queue.items.isEmpty else { return }
        flushTask = Task {
            var failures = 0
            while !Task.isCancelled, let credentials, !needsReconnection, !queue.items.isEmpty {
                let batch = Array(queue.items.prefix(LastFMClient.batchSize))
                do throws(LastFMError) {
                    try await client.scrobble(batch, credentials)
                    guard !Task.isCancelled else { return }
                    queue.removeFirst(batch.count)
                    (failures, notice) = (0, nil)
                } catch {
                    guard !Task.isCancelled else { return }
                    accountProblem(error)
                    if error.isRetryable {
                        notice = error.message
                        try? await Task.sleep(for: delays.retries[min(failures, delays.retries.count - 1)])
                        failures += 1
                    } else if case .rejected = error {
                        // Lot mal formé : le renvoyer échouerait toujours.
                        queue.removeFirst(batch.count)
                    }
                }
                pendingCount = queue.items.count
            }
            if !Task.isCancelled { flushTask = nil }
        }
    }

    private func accountProblem(_ error: LastFMError) {
        guard error == .invalidSession || error == .invalidKey else { return }
        needsReconnection = true
        notice = error.message
    }
}
