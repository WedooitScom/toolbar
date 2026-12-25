import Foundation

/// Tâche affichée dans le volet, quelle que soit sa source.
struct TaskItem: Identifiable, Equatable, Codable, Sendable {
    var id: String
    var title: String
    var due: Date?
    /// Échéance avec une heure ; sinon seul le jour compte.
    var dueHasTime = false
    var completed: Date?
    var order = 0
    var modified = Date.now
    /// Marque de suppression (liste Toolbar seulement), conservée 30 jours pour la synchronisation.
    var deleted: Date?

    init(id: String = UUID().uuidString, title: String, due: Date? = nil, dueHasTime: Bool = false, completed: Date? = nil,
         order: Int = 0, modified: Date = .now, deleted: Date? = nil) {
        (self.id, self.title, self.due, self.dueHasTime, self.completed) = (id, title, due, dueHasTime, completed)
        (self.order, self.modified, self.deleted) = (order, modified, deleted)
    }

    var isDone: Bool { completed != nil }

    /// En retard : l'heure est passée, ou le jour si l'échéance n'a pas d'heure.
    func isOverdue(now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let due, completed == nil else { return false }
        return dueHasTime ? due < now : calendar.startOfDay(for: due) < calendar.startOfDay(for: now)
    }
}

extension TaskItem: MergeRecord {
    var weight: Int { title.count + (completed == nil ? 0 : 1) }
}

enum TaskError: Error, Equatable, Sendable {
    case denied
    case unavailable
    case noList
    case failed(String)

    var message: String {
        switch self {
        case .denied: String(localized: "Accès à Rappels refusé. Autorisez Toolbar dans Réglages Système > Confidentialité et sécurité > Rappels.")
        case .unavailable: String(localized: "Rappels n’est pas disponible sur ce Mac.")
        case .noList: String(localized: "Aucune liste Rappels : choisissez-en une dans les Réglages.")
        case .failed(let text): String(localized: "Rappels : \(text)")
        }
    }
}

/// Source des tâches : Rappels d'Apple ou liste propre à Toolbar.
@MainActor
protocol TaskStore: AnyObject {
    /// Glisser pour réordonner : la source garde un ordre manuel.
    var canReorder: Bool { get }
    /// Changement venu d'ailleurs (autre app, autre Mac) : la liste est relue.
    var onChange: () -> Void { get set }
    /// Tâches à faire, puis terminées récemment.
    func items() async throws(TaskError) -> [TaskItem]
    func add(_ title: String) throws(TaskError)
    func setCompleted(_ id: String, _ done: Bool) throws(TaskError)
    func rename(_ id: String, to title: String) throws(TaskError)
    func delete(_ id: String) throws(TaskError)
    /// Place la tâche avant `target` (nil : à la fin).
    func move(_ id: String, before target: String?) throws(TaskError)
}

/// Liste de Toolbar, gardée avec les notes : même fichier chiffré, même synchronisation.
@MainActor
final class LocalTaskStore: TaskStore {
    let canReorder = true
    var onChange: () -> Void = {}
    private let notes: NotesModel
    private let clock: () -> Date

    init(notes: NotesModel, clock: @escaping () -> Date = { .now }) {
        (self.notes, self.clock) = (notes, clock)
        notes.onTasksApplied = { [weak self] in self?.onChange() }
    }

    func items() async throws(TaskError) -> [TaskItem] { notes.tasks.filter { $0.deleted == nil } }

    func add(_ title: String) throws(TaskError) {
        let now = clock()
        notes.updateTasks { tasks in
            let first = (tasks.filter { $0.deleted == nil }.map(\.order).min() ?? 1) - 1
            tasks.append(TaskItem(title: title, order: first, modified: now))
        }
    }

    func setCompleted(_ id: String, _ done: Bool) throws(TaskError) {
        let now = clock()
        change(id) { $0.completed = done ? now : nil; $0.modified = now }
    }

    func rename(_ id: String, to title: String) throws(TaskError) {
        let now = clock()
        change(id) { $0.title = title; $0.modified = now }
    }

    func delete(_ id: String) throws(TaskError) {
        let now = clock()
        change(id) { $0.deleted = now; $0.modified = now; $0.title = "" }
    }

    func move(_ id: String, before target: String?) throws(TaskError) {
        let now = clock()
        notes.updateTasks { tasks in
            var open = tasks.filter { $0.deleted == nil && $0.completed == nil }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
            guard let from = open.firstIndex(where: { $0.id == id }), id != target else { return }
            let moving = open.remove(at: from)
            let to = target.flatMap { t in open.firstIndex { $0.id == t } } ?? open.endIndex
            open.insert(moving, at: to)
            for (index, task) in open.enumerated() where task.order != index || task.id == id {
                guard let position = tasks.firstIndex(where: { $0.id == task.id }) else { continue }
                tasks[position].order = index
                tasks[position].modified = now
            }
        }
    }

    private func change(_ id: String, _ update: (inout TaskItem) -> Void) {
        notes.updateTasks { tasks in
            guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
            update(&tasks[index])
        }
    }
}
