@preconcurrency import EventKit
import Foundation

/// Accès à Rappels, sans jamais le demander de soi-même.
enum RemindersAccess: Equatable, Sendable {
    case notDetermined, denied, granted, unavailable

    static var current: Self {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .notDetermined: .notDetermined
        case .fullAccess: .granted
        case .denied, .restricted, .writeOnly: .denied
        @unknown default: .unavailable
        }
    }
}

/// Tâches de l'app Rappels, synchronisées par iCloud avec les autres appareils. Pas d'ordre manuel dans EventKit.
@MainActor
final class RemindersTaskStore: TaskStore {
    static let listKey = "tasks.reminderList"
    static let completedLimit = 20

    let canReorder = false
    var onChange: () -> Void = {}
    private let store = EKEventStore()
    private let defaults: UserDefaults
    private var observer: (any NSObjectProtocol)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Changements faits dans Rappels, sur ce Mac ou ailleurs : notification d'EventKit, pas de sondage.
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange() }
        }
    }

    /// Demande d'accès : appelée seulement par un clic sur « Activer ».
    func requestAccess() async -> RemindersAccess {
        do {
            return try await store.requestFullAccessToReminders() ? .granted : .denied
        } catch {
            return .unavailable
        }
    }

    /// Listes où l'on peut écrire, pour les Réglages.
    var lists: [(id: String, title: String)] {
        guard RemindersAccess.current == .granted else { return [] }
        return store.calendars(for: .reminder).filter(\.allowsContentModifications).map { ($0.calendarIdentifier, $0.title) }
    }

    var selectedList: String? {
        get { defaults.string(forKey: Self.listKey) }
        set { defaults.set(newValue, forKey: Self.listKey) }
    }

    private func calendar() throws(TaskError) -> EKCalendar {
        guard RemindersAccess.current == .granted else { throw .denied }
        if let id = selectedList, let calendar = store.calendar(withIdentifier: id) { return calendar }
        guard let calendar = store.defaultCalendarForNewReminders() else { throw .noList }
        return calendar
    }

    func items() async throws(TaskError) -> [TaskItem] {
        let calendar = try calendar()
        let open = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: [calendar])
        let done = store.predicateForCompletedReminders(withCompletionDateStarting: Date.now.addingTimeInterval(-30 * 86_400),
                                                        ending: nil, calendars: [calendar])
        let pending = await fetch(open)
        let completed = await fetch(done).sorted { ($0.completed ?? .distantPast) > ($1.completed ?? .distantPast) }
        let sorted = pending.sorted { ($0.due ?? .distantFuture, $0.order) < ($1.due ?? .distantFuture, $1.order) }
        return sorted + completed.prefix(Self.completedLimit)
    }

    private func fetch(_ predicate: NSPredicate) async -> [TaskItem] {
        await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let items = (reminders ?? []).map(Self.item)
                continuation.resume(returning: items)
            }
        }
    }

    private nonisolated static func item(_ reminder: EKReminder) -> TaskItem {
        let components = reminder.dueDateComponents
        let due = components.flatMap { Calendar.current.date(from: $0) }
        return TaskItem(id: reminder.calendarItemIdentifier, title: reminder.title ?? "", due: due,
                        dueHasTime: components?.hour != nil, completed: reminder.isCompleted ? reminder.completionDate ?? .now : nil,
                        order: Int(reminder.creationDate?.timeIntervalSince1970 ?? 0),
                        modified: reminder.lastModifiedDate ?? .distantPast)
    }

    func add(_ title: String) throws(TaskError) {
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = try calendar()
        try save(reminder)
    }

    func setCompleted(_ id: String, _ done: Bool) throws(TaskError) {
        let reminder = try find(id)
        reminder.isCompleted = done
        try save(reminder)
    }

    func rename(_ id: String, to title: String) throws(TaskError) {
        let reminder = try find(id)
        reminder.title = title
        try save(reminder)
    }

    func delete(_ id: String) throws(TaskError) {
        do { try store.remove(try find(id), commit: true) } catch let error as TaskError { throw error } catch { throw .failed(error.localizedDescription) }
    }

    func move(_ id: String, before target: String?) throws(TaskError) {}

    private func find(_ id: String) throws(TaskError) -> EKReminder {
        guard RemindersAccess.current == .granted else { throw .denied }
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { throw .failed(String(localized: "tâche introuvable")) }
        return reminder
    }

    private func save(_ reminder: EKReminder) throws(TaskError) {
        do { try store.save(reminder, commit: true) } catch { throw .failed(error.localizedDescription) }
    }
}
