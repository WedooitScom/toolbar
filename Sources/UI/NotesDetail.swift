import SwiftUI

/// Volet Notes : une pastille par note, « + » pour en créer, puis le texte de la note active.
struct NotesDetail: View {
    static let palette: [Color] = [
        Color(red: 1, green: 0.8, blue: 0.25), Color(red: 1, green: 0.55, blue: 0.25), Color(red: 1, green: 0.4, blue: 0.42),
        Color(red: 0.95, green: 0.45, blue: 0.8), Color(red: 0.66, green: 0.5, blue: 1), Color(red: 0.35, green: 0.65, blue: 1),
        Color(red: 0.36, green: 0.82, blue: 0.5),
    ]
    static func color(_ index: Int) -> Color { palette[((index % palette.count) + palette.count) % palette.count] }

    let model: NotesModel
    let tab: TabModel
    let actions: PanelActions
    @State private var pendingDelete: UUID?
    @State private var menuFor: UUID?

    var body: some View {
        if let failure = model.failure {
            Label { Text(failure.message).fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            }
        }
        if model.isEditable {
            pills
            if let id = pendingDelete ?? menuFor { confirmation(id) }
            NoteEditor(model: model, tab: tab)
                .frame(height: editorHeight)
                .padding(6)
                .background { RoundedRectangle(cornerRadius: 10).fill(Theme.chip).strokeBorder(Theme.chipRim, lineWidth: tab.isEditing ? 1.5 : 0.5) }
            footer
        }
    }

    /// Le texte prend la hauteur que l'écran laisse, sans dépasser une page confortable.
    private var editorHeight: CGFloat {
        let available = tab.availableHeight.isFinite ? tab.availableHeight : 800
        return min(max(available - 2 * Theme.screenMargin - 180, 140), 520)
    }

    private var pills: some View {
        HStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(model.notes.enumerated()), id: \.element.id) { index, note in
                            pill(note, index: index).id(note.id)
                        }
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.never)
                .onChange(of: model.activeID) { _, id in proxy.scrollTo(id) }
            }
            Button { model.create() } label: {
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .background { GlassChip(shape: .circle) }
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Nouvelle note")
            .help("Nouvelle note (⌘N)")
        }
    }

    private func pill(_ note: Note, index: Int) -> some View {
        let isActive = note.id == model.activeID
        let color = Self.color(note.color)
        return ZStack {
            if note.text.isEmpty {
                Circle().strokeBorder(color, lineWidth: 2)
            } else {
                Circle().fill(color)
            }
        }
        .frame(width: 16, height: 16)
        .padding(3)
        .overlay { if isActive { Circle().strokeBorder(Theme.selection, lineWidth: 1.5) } }
        .contentShape(.circle)
        .onTapGesture { model.select(note.id) }
        .onLongPressGesture(minimumDuration: 0.5) { menuFor = note.id }
        .contextMenu {
            Button("Vider") { model.clear(note.id) }.disabled(note.text.isEmpty)
            Button("Supprimer", role: .destructive) { requestDelete(note) }
        }
        .help(index < 9 ? "Note \(index + 1) (⌘\(index + 1))" : "Note \(index + 1)")
        // Le contenu n'est jamais lu à voix haute ailleurs que dans l'éditeur.
        .accessibilityElement()
        .accessibilityLabel(note.text.isEmpty ? String(localized: "Note \(index + 1), vide")
                                                : String(localized: "Note \(index + 1), \(note.text.count) caractères"))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.select(note.id) }
        .accessibilityAction(named: "Vider") { model.clear(note.id) }
        .accessibilityAction(named: "Supprimer") { requestDelete(note) }
    }

    private func requestDelete(_ note: Note) {
        menuFor = nil
        if note.text.isEmpty { model.delete(note.id) } else { pendingDelete = note.id }
    }

    @ViewBuilder
    private func confirmation(_ id: UUID) -> some View {
        let index = (model.notes.firstIndex { $0.id == id } ?? 0) + 1
        HStack(spacing: 6) {
            if pendingDelete == id {
                Text("Supprimer la note \(index) ?").lineLimit(1)
                Spacer(minLength: 0)
                DrawerButton(title: "Supprimer") {
                    model.delete(id)
                    pendingDelete = nil
                }
            } else {
                Text("Note \(index)").lineLimit(1)
                Spacer(minLength: 0)
                DrawerButton(title: "Vider") {
                    model.clear(id)
                    menuFor = nil
                }
                DrawerButton(title: "Supprimer") { if let note = model.notes.first(where: { $0.id == id }) { requestDelete(note) } }
            }
            DrawerButton(title: "Annuler") {
                pendingDelete = nil
                menuFor = nil
            }
        }
        .font(Theme.drawerDetail)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            DrawerButton(title: model.copiedAll ? "Copié" : "Copier tout") { actions.copyNote() }
                .fixedSize()
                .disabled(model.active.text.isEmpty)
            Spacer(minLength: 0)
            Text("\(model.active.text.count) car.")
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Theme.secondary)
                .help("Nombre de caractères")
                .accessibilityLabel("\(model.active.text.count) caractères")
            icon("square.and.arrow.up", label: "Exporter les notes en texte") {
                tab.endEditing()
                actions.exportNotes()
            }
            icon("trash", label: "Supprimer la note") { requestDelete(model.active) }
        }
        .font(Theme.drawerDetail)
    }

    private func icon(_ name: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).frame(width: 22, height: 22).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}
