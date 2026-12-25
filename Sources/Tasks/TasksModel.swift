import AppKit
import Observation

/// Volet Tâches : Rappels d'Apple si l'accès est donné, sinon la liste de Toolbar.
@MainActor @Observable
final class TasksModel {
    enum Source: String, Sendable { case reminders, local }
    static let sourceKey = "tasks.source"
    static let completionDelay: Duration = .milliseconds(700)

    private(set) var open: [TaskItem] = []
    private(set) var done: [TaskItem] = []
    /// Cochées à l'instant : encore affichées, le temps de l'animation.
    private(set) var completing: Set<String> = []
    private(set) var failure: String?
    private(set) var access: RemindersAccess
    var source: Source {
        didSet {
            defaults.set(source.rawValue, forKey: Self.sourceKey)
            Task { await reload() }
        }
    }

    /// Source réellement utilisée : Rappels seulement avec l'accès.
    var usesReminders: Bool { source == .reminders && access == .granted }
    var canReorder: Bool { activeStore.canReorder }
    /// Rappels choisi mais pas encore autorisé : le volet propose « Activer ».
    var needsActivation: Bool { source == .reminders && access == .notDetermined }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let local: any TaskStore
    @ObservationIgnored private let reminders: (any TaskStore)?
    @ObservationIgnored private let accessCheck: () -> RemindersAccess
    @ObservationIgnored private let requestAccess: () async -> RemindersAccess
    @ObservationIgnored private let completionDelay: Duration

    init(local: any TaskStore, reminders: (any TaskStore)?, defaults: UserDefaults = .standard,
         access: @escaping () -> RemindersAccess = { RemindersAccess.current },
         requestAccess: @escaping () async -> RemindersAccess = { .unavailable },
         completionDelay: Duration = TasksModel.completionDelay) {
        (self.local, self.reminders, self.defaults, self.accessCheck, self.requestAccess) = (local, reminders, defaults, access, requestAccess)
        self.completionDelay = completionDelay
        self.access = reminders == nil ? .unavailable : access()
        source = Source(rawValue: defaults.string(forKey: Self.sourceKey) ?? "") ?? .reminders
        local.onChange = { [weak self] in if self?.usesReminders == false { Task { await self?.reload() } } }
        reminders?.onChange = { [weak self] in if self?.usesReminders == true { Task { await self?.reload() } } }
    }

    private var activeStore: any TaskStore { usesReminders ? reminders ?? local : local }

    /// Clic sur « Activer » : seule demande d'accès à Rappels.
    func activateReminders() async {
        source = .reminders
        if access == .notDetermined { access = await requestAccess() }
        await reload()
    }

    func reload() async {
        access = reminders == nil ? .unavailable : accessCheck()
        do throws(TaskError) {
            let items = try await activeStore.items()
            open = items.filter { !$0.isDone || completing.contains($0.id) }
            done = Array(items.filter { $0.isDone && !completing.contains($0.id) }
                .sorted { ($0.completed ?? .distantPast) > ($1.completed ?? .distantPast) }.prefix(20))
            if !usesReminders { open.sort { ($0.order, $0.id) < ($1.order, $1.id) } }
            failure = source == .reminders && access == .denied ? TaskError.denied.message : nil
        } catch {
            failure = error.message
        }
    }

    func add(_ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        perform { try $0.add(title) }
    }

    /// Cocher : la tâche reste un instant, cochée, puis rejoint « Terminées ».
    func toggle(_ task: TaskItem) {
        if task.isDone {
            perform { try $0.setCompleted(task.id, false) }
            return
        }
        guard !completing.contains(task.id) else { return }
        completing.insert(task.id)
        if let index = open.firstIndex(where: { $0.id == task.id }) { open[index].completed = .now }
        let store = activeStore
        Task {
            try? await Task.sleep(for: completionDelay)
            do throws(TaskError) { try store.setCompleted(task.id, true) } catch { failure = error.message }
            completing.remove(task.id)
            await reload()
        }
    }

    func rename(_ task: TaskItem, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != task.title else { return }
        perform { try $0.rename(task.id, to: title) }
    }

    func delete(_ task: TaskItem) { perform { try $0.delete(task.id) } }

    func move(_ id: String, before target: String?) {
        guard canReorder else { return }
        perform { try $0.move(id, before: target) }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
    }

    private func perform(_ action: (any TaskStore) throws -> Void) {
        do {
            try action(activeStore)
            failure = nil
        } catch {
            failure = (error as? TaskError ?? .failed(error.localizedDescription)).message
        }
        Task { await reload() }
    }
}
