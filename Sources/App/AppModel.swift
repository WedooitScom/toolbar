import AppKit
import Observation

@MainActor @Observable
final class AppModel {
    private static let refreshInterval: Duration = .seconds(60)

    let tab = TabModel()
    let music: MusicModel
    private(set) var panel: PanelState { didSet { tab.panel = panel } }
    private(set) var google = GoogleSession.Status()
    let notifications: NotificationAccess
    let clipboard: ClipboardStore
    let shelf: ShelfStore
    let notes: NotesModel
    @ObservationIgnored let syncedValues: AppSyncedValues
    let sync: SyncEngine
    let tasks: TasksModel
    @ObservationIgnored let reminderStore: RemindersTaskStore
    @ObservationIgnored let reminders = MeetingReminders()
    @ObservationIgnored private(set) lazy var limitAlerts = LimitAlerts(notifier: notifications.notifier)
    /// Languette affichée : sinon un rappel passe par une notification.
    @ObservationIgnored var isTabVisible: () -> Bool = { true }
    @ObservationIgnored private var clipboardMonitor: ClipboardMonitor?

    @ObservationIgnored private var mediaCenter: MediaCenter?
    @ObservationIgnored private let usageStore = TokenUsageStore()
    @ObservationIgnored private let codexStore = CodexUsageStore()
    @ObservationIgnored private let session = GoogleSession()
    @ObservationIgnored private var lastGoogleRefresh = Date.distantPast
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var weatherTask: Task<Void, Never>?
    @ObservationIgnored private var lastWeatherAttempt = Date.distantPast
    @ObservationIgnored private var limitsTask: Task<Void, Never>?
    @ObservationIgnored private var lastLimitsAttempt = Date.distantPast

    convenience init() {
        let notes = NotesModel(), synced = AppSyncedValues(), reminders = RemindersTaskStore()
        self.init(music: MusicModel(favorites: RadioFavorites(), speaker: SpeakerModel(), player: MacPlayer(), lastfm: LastFMModel()),
                  notifier: SystemNotifier(), clipboard: ClipboardStore(), shelf: ShelfStore(), notes: notes, syncedValues: synced,
                  sync: SyncEngine(notes: notes, synced: synced),
                  tasks: TasksModel(local: LocalTaskStore(notes: notes), reminders: reminders, requestAccess: { await reminders.requestAccess() }),
                  reminderStore: reminders)
        start()
    }

    /// Assemble sans rien lancer ni lire : les tests y passent des données fictives.
    init(panel: PanelState = PanelState(), music: MusicModel, notifier: any Notifier, clipboard: ClipboardStore, shelf: ShelfStore, notes: NotesModel,
         syncedValues: AppSyncedValues, sync: SyncEngine, tasks: TasksModel, reminderStore: RemindersTaskStore) {
        (self.panel, self.music, self.clipboard, self.shelf, self.notes) = (panel, music, clipboard, shelf, notes)
        (self.syncedValues, self.sync, self.tasks, self.reminderStore) = (syncedValues, sync, tasks, reminderStore)
        notifications = NotificationAccess(notifier: notifier)
    }

    private func start() {
        Task { [tasks] in await tasks.reload() }
        panel.weather.place = UserDefaults.standard.decoded(WeatherPlace.self, forKey: Self.weatherPlaceKey)
        tab.panel = panel
        tab.onVisibleContentChange = { [weak self] in self?.visibleContentChanged() }
        music.onOutputChange = { [weak self] in self?.visibleContentChanged() }
        mediaCenter = MediaCenter(music: music)
        setUpReminders()
        setUpSync()
        let monitor = ClipboardMonitor { [weak self] pasteboard in
            let front = NSWorkspace.shared.frontmostApplication
            self?.clipboard.capture(from: pasteboard, frontApp: (front?.bundleIdentifier, front?.localizedName))
        }
        monitor.start()
        clipboardMonitor = monitor
        Task { [weak self] in await self?.notifications.refresh() }
        Task { [weak self] in
            while !Task.isCancelled {
                // Plus souvent près du seuil des alertes, jamais plus que toutes les 2 min.
                self?.refreshLimits(ifOlderThan: LimitAlerts.refreshInterval(for: self?.panel.limits.limits))
                self?.refreshWeather(ifOlderThan: 20 * 60)
                await self?.refresh()
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
    }

    func refresh() async {
        guard !panel.isRefreshing else { return }
        panel.isRefreshing = true
        async let google: Void = refreshGoogle()
        async let codex = codexStore.refresh()
        panel.usage = await usageStore.refresh()
        panel.codex = await codex
        limitAlerts.update(codex: panel.codex?.limits, isAuthorized: notifications.isAuthorized)
        await google
        panel.isRefreshing = false
    }

    /// « Actualiser » : toutes les sources, limites comprises.
    func refreshEverything() async {
        refreshLimits(ifOlderThan: 0)
        refreshWeather(ifOlderThan: 0)
        await refresh()
    }

    private func visibleContentChanged() {
        // Repli ou autre volet : ce qui est tapé est enregistré tout de suite.
        if tab.openItem != .notes { notes.flush() }
        // Ouverture du volet Notes : les changements des autres Macs sont relus.
        if tab.openItem == .notes, !tab.isEditing { sync.schedule(after: .zero) }
        if tab.openItem == .tasks, !tab.isEditing { Task { await tasks.reload() } }
        // Un fichier a pu être déplacé ou supprimé depuis la dernière ouverture.
        if tab.openItem == .shelf { shelf.refresh() }
        if tab.isExpanded {
            refreshLimits(ifOlderThan: 60)
            // Un mail lu dans le navigateur disparaît à la réouverture.
            if Date.now.timeIntervalSince(lastGoogleRefresh) > 30 { Task { await refreshGoogle() } }
        }
        // L'enceinte n'est lue souvent que si ses commandes sont affichées.
        let showsSpeaker = tab.openItem == .music && music.output == .kef
        music.speaker.setVisibility(!tab.isExpanded ? .hidden : showsSpeaker ? .drawer : .tab)
    }

    // MARK: - Rappels et notifications

    private func setUpReminders() {
        reminders.onShow = { [weak self] reminder in self?.show(reminder) }
        reminders.onEnd = { [weak self] reminder in self?.tab.endReminder(reminder.key) }
        reminders.observeSystem()
        tab.bar.observeSystem()
    }

    private func show(_ reminder: MeetingReminder) {
        if isTabVisible() {
            tab.show(reminder)
            return
        }
        // Languette masquée : une notification, seulement si macOS l'autorise déjà.
        Task {
            await notifications.refresh()
            guard notifications.isAuthorized else { return }
            let event = reminder.event
            notifications.notifier.post(id: "reminder-\(reminder.key)", title: event.title.isEmpty ? String(localized: "Réunion") : event.title,
                                        body: String(localized: "\(ReminderCard.countdown(to: event.start, now: .now)), à \(Format.time(event.start))."),
                                        target: .agenda, at: nil)
        }
    }

    /// Après l'activation d'une alerte : la lecture en cours suffit, sans relancer la commande.
    func refreshLimitAlerts() {
        limitAlerts.update(panel.limits.limits, isAuthorized: notifications.isAuthorized)
        limitAlerts.update(codex: panel.codex?.limits, isAuthorized: notifications.isAuthorized)
    }

    /// Clic sur une notification : la languette s'ouvre sur le volet concerné, sans prendre le focus.
    func open(_ target: NotificationTarget) {
        guard isTabVisible() else { return }
        tab.expand(withPointer: false)
        tab.open(target.item)
    }

    // MARK: - Synchronisation

    private func setUpSync() {
        syncedValues.onApplied = { [weak self] keys in self?.syncedValuesApplied(keys) }
        music.lastfm.onCredentialsChange = { [weak self] in self?.sync.localValuesChanged(secrets: true) }
        music.lastfm.kefGate = { [weak self] key, nowPlaying in
            guard let sync = self?.sync else { return true }
            return nowPlaying ? sync.claimKef(key) : sync.ownsKef(key)
        }
        sync.isEditing = { [weak self] in self?.tab.isEditing ?? false }
        tab.onEditingEnd = { [weak self] in self?.notes.flush(); self?.sync.schedule(after: .seconds(1)) }
        sync.start()
    }

    /// Réglages reçus d'un autre Mac : les modèles qui les gardent en mémoire les relisent.
    private func syncedValuesApplied(_ keys: Set<String>) {
        let defaults = UserDefaults.standard
        if keys.contains(RadioFavorites.key) { music.favorites.reload() }
        if keys.contains(MusicModel.badgeKey) { music.showsBadge = defaults.object(forKey: MusicModel.badgeKey) as? Bool ?? true }
        if keys.contains(ClipboardStore.excludedKey) { clipboard.excluded = defaults.stringArray(forKey: ClipboardStore.excludedKey) ?? [] }
        let lastfm = music.lastfm
        if keys.contains("lastfmEnabled") { lastfm.isEnabled = defaults.object(forKey: "lastfmEnabled") as? Bool ?? true }
        if keys.contains("lastfmMac") { lastfm.sendsMac = defaults.object(forKey: "lastfmMac") as? Bool ?? true }
        if keys.contains("lastfmKef") { lastfm.sendsKef = defaults.object(forKey: "lastfmKef") as? Bool ?? true }
        if keys.contains(SyncedSettings.lastfmKey) { lastfm.reloadCredentials() }
        if keys.contains(Self.weatherPlaceKey) {
            weatherTask?.cancel()
            weatherTask = nil
            panel.weather = WeatherState(place: defaults.decoded(WeatherPlace.self, forKey: Self.weatherPlaceKey))
            refreshWeather(ifOlderThan: 0)
        }
        if keys.contains(SyncedSettings.googleKey) {
            Task { [session] in await session.reload() }
            Task { [weak self] in await self?.refreshGoogle() }
        }
    }

    // MARK: - Météo

    static let weatherPlaceKey = "weatherPlace"

    func setWeatherPlace(_ place: WeatherPlace?) {
        if let place { UserDefaults.standard.encode(place, forKey: Self.weatherPlaceKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.weatherPlaceKey) }
        weatherTask?.cancel()
        weatherTask = nil
        panel.weather = WeatherState(place: place)
        refreshWeather(ifOlderThan: 0)
    }

    private func refreshWeather(ifOlderThan age: TimeInterval) {
        let now = Date.now
        if let report = panel.weather.report, now.timeIntervalSince(report.readAt) > WeatherReport.maximumAge {
            panel.weather.report = nil
        }
        guard let place = panel.weather.place, weatherTask == nil, now.timeIntervalSince(lastWeatherAttempt) >= age else { return }
        lastWeatherAttempt = now
        weatherTask = Task {
            do {
                let report = try await WeatherClient().report(for: place)
                // La ville a pu changer pendant la requête.
                guard !Task.isCancelled else { return }
                panel.weather = WeatherState(place: place, report: report)
            } catch {
                guard !Task.isCancelled else { return }
                panel.weather.failure = (error as? WeatherError)?.message ?? error.localizedDescription
            }
            weatherTask = nil
        }
    }

    // MARK: - Limites d'abonnement

    /// Une seule commande à la fois.
    func refreshLimits(ifOlderThan age: TimeInterval) {
        let now = Date.now
        if let current = panel.limits.limits?.current(at: now), current != panel.limits.limits {
            panel.limits.limits = current.isEmpty ? nil : current
        }
        guard limitsTask == nil, now.timeIntervalSince(lastLimitsAttempt) >= age else { return }
        lastLimitsAttempt = now
        limitsTask = Task {
            do throws(LimitsError) {
                let limits = try await ClaudeUsageCommand.configured().limits()
                panel.limits = LimitsState(limits: limits, isLoading: false)
                await notifications.refresh()
                limitAlerts.update(limits, isAuthorized: notifications.isAuthorized)
            } catch {
                panel.limits.failure = error.message
                panel.limits.isLoading = false
            }
            limitsTask = nil
        }
    }

    // MARK: - Google

    func saveGoogleClient(id: String, secret: String) async {
        panel.googleNotice = nil
        do {
            try await session.configure(clientID: id, clientSecret: secret)
        } catch {
            panel.googleNotice = message(for: error)
        }
        await refreshGoogle()
        sync.localValuesChanged(secrets: true)
    }

    func connectGoogle() {
        guard connectTask == nil else { return }
        panel.isConnecting = true
        panel.googleNotice = nil
        connectTask = Task {
            do {
                try await session.connect { url in await MainActor.run { NSWorkspace.shared.open(url) } }
            } catch is CancellationError {
                // Annulation demandée par l'utilisateur : rien à signaler.
            } catch {
                panel.googleNotice = message(for: error)
            }
            panel.isConnecting = false
            connectTask = nil
            await refreshGoogle()
            sync.localValuesChanged(secrets: true)
        }
    }

    func cancelConnection() {
        connectTask?.cancel()
    }

    func disconnectGoogle() async {
        panel.googleNotice = nil
        do {
            if try await !session.disconnect() {
                panel.googleNotice = String(localized: "Déconnecté de ce Mac, mais Google n’a pas confirmé la révocation. Vous pouvez retirer l’accès depuis votre compte Google.")
            }
        } catch {
            panel.googleNotice = message(for: error)
        }
        await refreshGoogle()
        sync.localValuesChanged(secrets: true)
    }

    private func refreshGoogle() async {
        let start = Date.now
        lastGoogleRefresh = start
        async let mail = section { [session] in try await GmailClient(session: session).summary() }
        async let agenda = section { [session] in try await CalendarClient(session: session).summary() }
        let sections = await (mail, agenda)
        // Une actualisation plus récente donnera le bon résultat.
        guard start == lastGoogleRefresh else { return }
        (panel.mail, panel.agenda) = sections
        switch sections.1 {
        case .loaded(let agenda):
            reminders.update(agenda.timed)
            tab.bar.update(events: agenda.timed)
        case .notConfigured, .disconnected, .expired:
            reminders.update([])
            tab.bar.update(events: [])
        // Échec passager : les rappels déjà connus restent valables.
        case .loading, .failed: break
        }
        do {
            google = try await session.status()
        } catch {
            panel.googleNotice = message(for: error)
        }
    }

    private nonisolated func section<Value>(
        _ load: @Sendable () async throws -> Value
    ) async -> GoogleSection<Value> {
        do { return .loaded(try await load()) } catch { return GoogleSection(error: error) }
    }

    private func message(for error: any Error) -> String {
        (error as? GoogleError)?.message ?? error.localizedDescription
    }
}
