import Foundation
import Testing
@testable import ToolbarKit

/// Faux Rappels : jamais le vrai magasin EventKit, aucune demande d'accès.
@MainActor
final class FakeTaskStore: TaskStore {
    let canReorder = false
    var onChange: () -> Void = {}
    var tasks: [TaskItem] = []
    var calls: [String] = []

    func items() async throws(TaskError) -> [TaskItem] { tasks }
    func add(_ title: String) throws(TaskError) { calls.append("add \(title)"); tasks.append(TaskItem(id: "r\(tasks.count)", title: title)) }
    func setCompleted(_ id: String, _ done: Bool) throws(TaskError) {
        calls.append("done \(id) \(done)")
        if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].completed = done ? .now : nil }
    }
    func rename(_ id: String, to title: String) throws(TaskError) {
        calls.append("rename \(id) \(title)")
        if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].title = title }
    }
    func delete(_ id: String) throws(TaskError) { calls.append("delete \(id)"); tasks.removeAll { $0.id == id } }
    func move(_ id: String, before target: String?) throws(TaskError) { calls.append("move") }
}

@MainActor @Suite struct TasksModelTests {
    final class Access { var value = RemindersAccess.notDetermined; var requests = 0 }

    private func model(access: Access, reminders: FakeTaskStore = FakeTaskStore(), notes: NotesModel = NotesModel(vault: nil),
                       defaults: MemoryDefaults = MemoryDefaults()) -> TasksModel {
        TasksModel(local: LocalTaskStore(notes: notes), reminders: reminders, defaults: defaults,
                   access: { access.value }, requestAccess: { access.requests += 1; access.value = .granted; return .granted },
                   completionDelay: .milliseconds(20))
    }

    @Test func accessIsAskedOnlyOnActivate() async {
        let access = Access()
        let reminders = FakeTaskStore()
        reminders.tasks = [TaskItem(id: "a", title: "Tâche fictive Rappels")]
        let tasks = model(access: access, reminders: reminders)
        await tasks.reload()
        #expect(tasks.needsActivation && access.requests == 0)
        #expect(!tasks.usesReminders && tasks.open.isEmpty)
        await tasks.activateReminders()
        #expect(access.requests == 1 && tasks.usesReminders)
        #expect(tasks.open.map(\.title) == ["Tâche fictive Rappels"])
        #expect(!tasks.canReorder)
    }

    @Test func deniedFallsBackToToolbarList() async {
        let access = Access()
        access.value = .denied
        let tasks = model(access: access)
        tasks.add("tâche locale fictive")
        await tasks.reload()
        #expect(!tasks.usesReminders && tasks.failure == TaskError.denied.message)
        #expect(tasks.open.map(\.title) == ["tâche locale fictive"] && tasks.canReorder)
        #expect(access.requests == 0)
    }

    @Test func completingAnimatesThenMovesToDone() async throws {
        let access = Access()
        access.value = .granted
        let reminders = FakeTaskStore()
        reminders.tasks = [TaskItem(id: "a", title: "A"), TaskItem(id: "b", title: "B")]
        let tasks = model(access: access, reminders: reminders)
        await tasks.reload()
        tasks.toggle(tasks.open[0])
        // Encore affichée, cochée, le temps de l'animation.
        #expect(tasks.open.count == 2 && tasks.open[0].isDone && tasks.completing == ["a"])
        try await Task.sleep(for: .milliseconds(150))
        #expect(tasks.open.map(\.id) == ["b"] && tasks.done.map(\.id) == ["a"])
        tasks.rename(tasks.open[0], to: "  B renommée ")
        tasks.delete(tasks.done[0])
        #expect(reminders.calls == ["done a true", "rename b B renommée", "delete a"])
    }

    @Test func toolbarListPersistsReordersAndSyncsWithNotes() async throws {
        let access = Access()
        let notes = NotesModel(vault: nil)
        let tasks = model(access: access, notes: notes)
        tasks.source = .local
        for title in ["un", "deux", "trois"] { tasks.add(title) }
        await tasks.reload()
        // Les nouvelles tâches arrivent en haut.
        #expect(tasks.open.map(\.title) == ["trois", "deux", "un"])
        tasks.move(tasks.open[2].id, before: tasks.open[0].id)
        await tasks.reload()
        #expect(tasks.open.map(\.title) == ["un", "trois", "deux"])
        tasks.delete(tasks.open[1])
        await tasks.reload()
        #expect(tasks.open.map(\.title) == ["un", "deux"])
        // Enregistrées avec les notes, suppression comprise pour la synchronisation.
        #expect(notes.document.tasks.count == 3 && notes.document.tasks.contains { $0.deleted != nil })
    }

    @Test func overdueAndDueFormatting() {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let late = TaskItem(title: "x", due: now.addingTimeInterval(-60), dueHasTime: true)
        let today = TaskItem(title: "x", due: now.addingTimeInterval(-60), dueHasTime: false)
        #expect(late.isOverdue(now: now, calendar: calendar))
        #expect(!today.isOverdue(now: now, calendar: calendar) || !calendar.isDate(today.due!, inSameDayAs: now))
        #expect(Format.due(TaskItem(title: "x", due: now.addingTimeInterval(86_400)), now: now, calendar: calendar) == "Demain")
        #expect(Format.due(TaskItem(title: "x"), now: now) == nil)
    }
}

@MainActor @Suite struct TaskSyncTests {
    @Test func toolbarTasksMergeBetweenMacs() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "toolbar-tasks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "CloudDocs"), withIntermediateDirectories: true)
        let folder = CloudFolder(url: root.appending(path: "CloudDocs/Toolbar"))
        let a = SyncEngineTests.Mac(folder, state: root.appending(path: "a.json"))
        let b = SyncEngineTests.Mac(folder, state: root.appending(path: "b.json"))
        let storeA = LocalTaskStore(notes: a.notes), storeB = LocalTaskStore(notes: b.notes)
        try storeA.add("tâche fictive A")
        await a.engine.enable(passphrase: "phrase de test fictive")
        try storeB.add("tâche fictive B")
        await b.engine.enable(passphrase: "phrase de test fictive")
        #expect(Set(b.notes.tasks.map(\.title)) == ["tâche fictive A", "tâche fictive B"])
        let shared = try #require(b.notes.tasks.first { $0.title == "tâche fictive A" })
        try storeB.setCompleted(shared.id, true)
        b.notes.flush()
        await b.engine.sync()
        await a.engine.sync()
        #expect(a.notes.tasks.first { $0.id == shared.id }?.isDone == true)
        #expect(a.notes.tasks.count == 2)
    }
}
