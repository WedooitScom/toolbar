import SwiftUI
import UniformTypeIdentifiers

/// Volet Étagère : les fichiers déposés, du plus récent au plus ancien, à faire glisser vers une autre app.
struct ShelfDetail: View {
    static let maximumListHeight: CGFloat = 380

    let store: ShelfStore
    let tab: TabModel
    let actions: PanelActions
    @State private var selection = Set<UUID>()
    /// Point de départ d'une sélection étendue avec Maj.
    @State private var anchor: UUID?

    var body: some View {
        if store.items.isEmpty {
            DrawerNote("Déposez ici des fichiers ou des dossiers, puis faites-les glisser vers une autre app.")
            DrawerNote("Les fichiers restent à leur place : l’étagère ne garde que leur adresse.")
        } else {
            HStack(spacing: 6) {
                DrawerButton(title: "Tout retirer") {
                    store.removeAll()
                    selection = []
                }
            }
            .font(Theme.drawerDetail)
            Group {
                if selection.count > 1 {
                    Text("\(selection.count) éléments choisis : glissez-en un pour les emporter tous.")
                } else {
                    Text("Glissez vers une autre app. ⌘-clic pour en choisir plusieurs.")
                }
            }
            .font(Theme.drawerDetail).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(store.items) { item in
                        ShelfRow(item: item, status: store.status(of: item.id), isSelected: selection.contains(item.id),
                                 handler: handler(for: item), actions: actions, remove: { remove(item.id) })
                    }
                }
                .padding(.horizontal, 6)
            }
            // À la hauteur de la liste, sans dépasser le maximum : au-delà, elle défile.
            .frame(maxHeight: Self.maximumListHeight)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, -6)
            .onChange(of: store.items.map(\.id)) { _, ids in selection.formIntersection(ids) }
        }
    }

    private func remove(_ id: UUID) {
        store.remove(id)
        selection.remove(id)
    }

    private func handler(for item: ShelfItem) -> ShelfDragView.Handler {
        ShelfDragView.Handler(
            click: { modifiers, count in click(item, modifiers: modifiers, count: count) },
            clickEnded: {
                // Clic simple sur un élément d'une sélection multiple : elle n'est réduite qu'au relâchement,
                // pour pouvoir encore glisser le tout.
                if selection.count > 1, selection.contains(item.id) { selection = [item.id]; anchor = item.id }
            },
            dragItems: {
                // Un élément hors de la sélection part seul et devient la sélection.
                if !selection.contains(item.id) { selection = [item.id]; anchor = item.id }
                return store.draggableURLs(for: selection)
            },
            dragBegan: { tab.beginDrag() },
            dragEnded: { ids, operation in
                store.dropped(ids, operation: operation)
                selection.formIntersection(store.items.map(\.id))
                tab.endDrag()
            })
    }

    /// Comme le Finder : clic simple, ⌘ pour ajouter ou ôter, Maj pour étendre, double-clic pour ouvrir.
    private func click(_ item: ShelfItem, modifiers: NSEvent.ModifierFlags, count: Int) {
        if count == 2 {
            if store.status(of: item.id) != .missing { actions.openFile(item.url) }
            return
        }
        if modifiers.contains(.command) {
            if selection.remove(item.id) == nil { selection.insert(item.id) }
            anchor = item.id
        } else if modifiers.contains(.shift), let anchor, let start = store.items.firstIndex(where: { $0.id == anchor }),
                  let end = store.items.firstIndex(where: { $0.id == item.id }) {
            selection = Set(store.items[min(start, end)...max(start, end)].map(\.id))
        } else if !selection.contains(item.id) {
            selection = [item.id]
            anchor = item.id
        }
    }
}

private struct ShelfRow: View {
    let item: ShelfItem
    let status: ShelfItem.Status
    let isSelected: Bool
    let handler: ShelfDragView.Handler
    let actions: PanelActions
    let remove: () -> Void
    @State private var isHovered = false

    private var isMissing: Bool { status == .missing }

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            HStack(spacing: 8) {
                icon
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(isMissing ? Theme.secondary : Theme.primary)
                    detail.font(Theme.drawerDetail).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, HoverRowStyle.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isSelected || isHovered {
                    RoundedRectangle(cornerRadius: 7).fill(Theme.track)
                        .strokeBorder(Theme.chipRim, lineWidth: 0.5)
                        .opacity(isSelected ? 1 : 0.55)
                        .padding(.horizontal, -6)
                }
            }
            .overlay { ShelfDragArea(handler: handler, onHover: { isHovered = $0 }).accessibilityHidden(true) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("Faites glisser vers une autre app. Double-clic pour ouvrir.")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            button("magnifyingglass", label: "Afficher dans le Finder") { actions.revealFile(item.url) }.disabled(isMissing)
            button("arrow.up.forward.app", label: "Ouvrir") { actions.openFile(item.url) }.disabled(isMissing)
            button("xmark", label: "Retirer", action: remove)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if isMissing {
            Image(systemName: "questionmark.folder").font(Theme.symbol).foregroundStyle(Theme.secondary)
                .frame(width: 28, height: 28)
        } else {
            Image(nsImage: ShelfIcons.icon(for: item.url)).resizable().frame(width: 28, height: 28)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch status {
        case .missing: Text("Introuvable").foregroundStyle(Theme.warning)
        case .file(let size): Text(Self.size(size)).foregroundStyle(Theme.secondary)
        case .folder(let kind): Text(kind ?? String(localized: "Dossier")).foregroundStyle(Theme.secondary)
        }
    }

    static func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file).locale(Format.locale))
    }

    private var accessibilityLabel: String {
        let detail = switch status {
        case .missing: String(localized: "Introuvable")
        case .file(let size): Self.size(size)
        case .folder(let kind): kind ?? String(localized: "Dossier")
        }
        return [item.name, detail].joined(separator: ", ")
    }

    private func button(_ name: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .frame(width: 20, height: 20)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(Text(label))
        .accessibilityLabel(label)
    }
}

/// Icônes du Finder, gardées le temps de l'app : chaque rendu en redemanderait une.
@MainActor
enum ShelfIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for url: URL) -> NSImage {
        if let icon = cache[url.path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[url.path] = icon
        return icon
    }
}

// MARK: - Glisser vers une autre app

private struct ShelfDragArea: NSViewRepresentable {
    let handler: ShelfDragView.Handler
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> ShelfDragView { ShelfDragView() }
    func updateNSView(_ view: ShelfDragView, context: Context) {
        view.handler = handler
        view.onHover = onHover
    }
}

/// Zone d'une ligne qui reçoit clics et glisser. SwiftUI ne sait faire glisser qu'un élément à la fois, et ne dit pas
/// si le dépôt a réussi : AppKit fait les deux.
final class ShelfDragView: NSView, NSDraggingSource {
    struct Handler {
        var click: (NSEvent.ModifierFlags, Int) -> Void = { _, _ in }
        /// Relâché sans glisser, après un clic simple.
        var clickEnded: () -> Void = {}
        /// Éléments à emporter, appelé au début du glisser.
        var dragItems: () -> [(id: UUID, url: URL)] = { [] }
        var dragBegan: () -> Void = {}
        /// Éléments emportés et opération retenue par la cible (vide si le dépôt a échoué).
        var dragEnded: ([UUID], NSDragOperation) -> Void = { _, _ in }
    }

    var handler = Handler()
    var onHover: (Bool) -> Void = { _ in }
    private var mouseDown: NSEvent?
    private var draggedIDs: [UUID] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// L'app est en arrière-plan : le premier clic doit agir.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { onHover(false) }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDown = event
        handler.click(event.modifierFlags.intersection(.deviceIndependentFlagsMask), event.clickCount)
    }

    override func mouseUp(with event: NSEvent) {
        if let start = mouseDown, start.clickCount == 1, start.modifierFlags.intersection([.command, .shift]).isEmpty { handler.clickEnded() }
        mouseDown = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDown else { return }
        let a = start.locationInWindow, b = event.locationInWindow
        guard hypot(b.x - a.x, b.y - a.y) > 3 else { return }
        mouseDown = nil
        let items = handler.dragItems()
        guard !items.isEmpty else { return }
        draggedIDs = items.map(\.id)
        let origin = convert(start.locationInWindow, from: nil)
        let dragging = items.enumerated().map { index, item in
            let draggingItem = NSDraggingItem(pasteboardWriter: item.url as NSURL)
            let offset = CGFloat(min(index, 4)) * 4
            draggingItem.setDraggingFrame(CGRect(x: origin.x - 16 + offset, y: origin.y - 16 - offset, width: 32, height: 32),
                                          contents: NSWorkspace.shared.icon(forFile: item.url.path))
            return draggingItem
        }
        handler.dragBegan()
        let session = beginDraggingSession(with: dragging, event: start, source: self)
        session.draggingFormation = items.count > 1 ? .pile : .none
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    /// Hors de Toolbar seulement, et jamais un déplacement : le fichier reste où il est.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        Self.operationMask(for: context)
    }

    static func operationMask(for context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let ids = draggedIDs
        draggedIDs = []
        handler.dragEnded(ids, operation)
    }
}

// MARK: - Dépôt sur la pastille et le volet

extension View {
    /// Fichiers déposés sur cette vue : ils vont sur l'étagère. `targeted` suit leur passage au-dessus.
    @ViewBuilder
    func shelfDrop(_ store: ShelfStore?, targeted: @escaping (Bool) -> Void = { _ in }) -> some View {
        if let store { modifier(ShelfDropTarget(store: store, targeted: targeted)) } else { self }
    }
}

private struct ShelfDropTarget: ViewModifier {
    let store: ShelfStore
    let targeted: (Bool) -> Void
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: [UTType.fileURL], isTargeted: $isTargeted) { providers in
                ShelfDrop.load(providers) { [store] in store.add($0) }
                return true
            }
            .onChange(of: isTargeted) { _, isTargeted in targeted(isTargeted) }
    }
}
