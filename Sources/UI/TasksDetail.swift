import SwiftUI

/// Volet Tâches : ajout rapide, liste à cocher, terminées repliables.
struct TasksDetail: View {
    let model: TasksModel
    let tab: TabModel
    @State private var draft = ""
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var showsDone = false

    var body: some View {
        if model.needsActivation { activation }
        if let failure = model.failure {
            VStack(alignment: .leading, spacing: 6) {
                Label { Text(failure).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                }
                if model.access == .denied {
                    Button("Ouvrir Réglages Système") { model.openPrivacySettings() }.controlSize(.small)
                    Text("En attendant, la liste de Toolbar est utilisée.").font(.caption).foregroundStyle(Theme.secondary)
                }
            }
        }
        addRow
        list
    }

    private var activation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Utiliser Rappels d’Apple ? Vos tâches suivront sur vos Macs et votre iPhone.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Activer") { Task { await model.activateReminders() } }
                Button("Liste Toolbar") { model.source = .local }
            }
            .controlSize(.small)
        }
        .padding(8)
        .background { RoundedRectangle(cornerRadius: 10).fill(Theme.chip) }
    }

    private var addRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
            TaskField(placeholder: String(localized: "Nouvelle tâche"), text: $draft, onFocusRequest: { tab.beginEditing() },
                      onSubmit: { model.add(draft); draft = "" }, onEscape: { draft = ""; tab.endEditing() })
                .frame(height: 20)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: 10).fill(Theme.chip)
                .strokeBorder(Theme.chipRim, lineWidth: tab.isEditing && renaming == nil ? 1.5 : 0.5)
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if model.open.isEmpty && model.done.isEmpty {
                    Text("Aucune tâche").foregroundStyle(Theme.secondary).padding(.vertical, 6)
                }
                ForEach(model.open) { task in
                    row(task)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                        .modifier(Reorder(enabled: model.canReorder, id: task.id) { model.move($0, before: task.id) })
                }
                if !model.done.isEmpty {
                    Button {
                        withAnimation(.snappy) { showsDone.toggle() }
                    } label: {
                        Label("Terminées (\(model.done.count))", systemImage: showsDone ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                    if showsDone { ForEach(model.done) { row($0) } }
                }
            }
            .animation(.snappy, value: model.open.map(\.id))
        }
        .frame(maxHeight: 360)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ task: TaskItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { withAnimation(.snappy) { model.toggle(task) } } label: {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(task.isDone ? Theme.secondary : Theme.primary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isDone ? "Marquer à faire" : "Terminer")
            VStack(alignment: .leading, spacing: 1) {
                if renaming == task.id {
                    TaskField(placeholder: String(localized: "Titre"), text: $renameText, focusOnAppear: true, onFocusRequest: { tab.beginEditing() },
                              onSubmit: { model.rename(task, to: renameText); renaming = nil; tab.endEditing() },
                              onEscape: { renaming = nil; tab.endEditing() })
                        .frame(height: 18)
                } else {
                    Text(task.title)
                        .strikethrough(task.isDone)
                        .foregroundStyle(task.isDone ? Theme.secondary : Theme.primary)
                        .lineLimit(2)
                        .onTapGesture(count: 2) { startRenaming(task) }
                }
                if let due = Format.due(task) {
                    Text(due).font(.caption)
                        .foregroundStyle(task.isOverdue() ? AnyShapeStyle(Color.red) : AnyShapeStyle(Theme.secondary))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .contentShape(.rect)
        .contextMenu {
            Button("Renommer") { startRenaming(task) }
            Button("Supprimer", role: .destructive) { model.delete(task) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([task.title, Format.due(task), task.isDone ? String(localized: "terminée") : nil].compactMap(\.self).joined(separator: ", "))
    }

    private func startRenaming(_ task: TaskItem) {
        renameText = task.title
        renaming = task.id
        tab.beginEditing()
    }
}

/// Glisser une tâche sur une autre la place avant elle (liste Toolbar seulement).
private struct Reorder: ViewModifier {
    let enabled: Bool
    let id: String
    let onDrop: (String) -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .draggable(id)
                .dropDestination(for: String.self) { items, _ in
                    guard let moved = items.first, moved != id else { return false }
                    onDrop(moved)
                    return true
                }
        } else {
            content
        }
    }
}
