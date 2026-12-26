import Foundation
import Observation

/// État d'interaction de la languette. Reçoit des positions de pointeur, ne connaît pas les fenêtres.
@MainActor @Observable
final class TabModel {
    struct Delays {
        var collapse = Duration.milliseconds(400)
        /// Après un changement de période, le volet peut se déplacer sous le pointeur.
        var collapseAfterPeriodChange = Duration.milliseconds(1500)
        var open = Duration.milliseconds(90)
        /// Laisse voir la languette avant que le volet ne sorte.
        var openAfterExpanding = Duration.milliseconds(350)
    }

    var panel = PanelState()
    var period = UsagePeriod.today {
        didSet { hasNewPeriod = true }
    }
    /// Hauteur d'écran, que le volet ne dépasse pas.
    var availableHeight: CGFloat = .infinity
    var drawerHeight: CGFloat = 130
    var isPinned = false { didSet { if isPinned { cancelCollapse() } } }
    private(set) var isExpanded = false
    private(set) var openItem: TabItem?
    /// Rappel avant réunion en tête du volet Calendrier.
    private(set) var reminder: MeetingReminder?
    /// Saisie dans une note : seul moment où la languette prend le clavier. Elle reste alors ouverte.
    private(set) var isEditing = false
    /// Dernier élément survolé ou ouvert : le volet sort en face de lui.
    private var anchorItem: TabItem?
    /// Glisser de fichiers en cours, vers l'étagère ou depuis elle : ni repli, ni changement de volet au survol.
    @ObservationIgnored private(set) var isDragging = false

    @ObservationIgnored var onExpansionChange: (Bool) -> Void = { _ in }
    /// Déploiement, repli ou changement de volet : les sources s'adaptent à ce qui est visible.
    @ObservationIgnored var onVisibleContentChange: () -> Void = {}
    /// Début ou fin de saisie : le panneau devient clé, puis rend le clavier.
    @ObservationIgnored var onEditingChange: (Bool) -> Void = { _ in }
    /// Fin de la saisie : les changements distants mis de côté peuvent être appliqués.
    @ObservationIgnored var onEditingEnd: () -> Void = {}
    /// Fin d'un glisser : la position du pointeur décide alors du repli.
    @ObservationIgnored var onDragEnd: () -> Void = {}
    @ObservationIgnored private let delays: Delays
    @ObservationIgnored private var hasNewPeriod = false
    @ObservationIgnored private var hasJustExpanded = false
    /// Ouverture sans pointeur (VoiceOver) : pas de repli tant qu'il n'est pas entré dans la forme.
    @ObservationIgnored private var awaitsPointer = false
    @ObservationIgnored private var collapseTask: Task<Void, Never>?
    @ObservationIgnored private var openTask: (item: TabItem, task: Task<Void, Never>)?

    init(delays: Delays = Delays()) {
        self.delays = delays
    }

    let layout = TabLayout(itemCount: TabItem.allCases.count, separators: TabItem.separators)

    var outline: TabOutline {
        guard isExpanded else { return TabLayout.collapsed }
        return layout.outline(openIndex: Self.index(openItem), anchorIndex: Self.index(anchorItem),
                              drawerHeight: drawerHeight, availableHeight: availableHeight)
    }

    private static func index(_ item: TabItem?) -> Int? { item.flatMap(TabItem.allCases.firstIndex) }

    func expand(withPointer: Bool = true) {
        guard !isExpanded else { return }
        awaitsPointer = !withPointer
        isExpanded = true
        hasJustExpanded = true
        onExpansionChange(true)
        onVisibleContentChange()
    }

    /// Fichiers amenés sur le bord de l'écran : déploie tout de suite sur l'Étagère, sans délai de survol,
    /// et reste ouvert jusqu'à la fin du glisser.
    func receiveDrag() {
        beginDrag()
        expand()
        if openItem != .shelf { open(.shelf) }
    }

    func beginDrag() {
        isDragging = true
        cancelCollapse()
        cancelOpening()
    }

    func endDrag() {
        guard isDragging else { return }
        isDragging = false
        onDragEnd()
    }

    /// Déploie sans prendre le focus ni le pointeur, sur le Calendrier, maintenu ouvert comme épinglé.
    func show(_ reminder: MeetingReminder) {
        self.reminder = reminder
        isPinned = true
        expand(withPointer: false)
        open(.agenda)
    }

    /// Repli à la fin du rappel, s'il est toujours affiché.
    func endReminder(_ key: String) {
        guard reminder?.key == key else { return }
        collapse()
    }

    func beginEditing() {
        guard isExpanded, openItem == .notes || openItem == .tasks, !isEditing else { return }
        cancelCollapse()
        isEditing = true
        onEditingChange(true)
    }

    func endEditing() {
        guard isEditing else { return }
        isEditing = false
        onEditingChange(false)
        onEditingEnd()
    }

    func collapse() {
        guard isExpanded else { return }
        endEditing()
        cancelCollapse()
        cancelOpening()
        isExpanded = false
        isPinned = false
        isDragging = false
        reminder = nil
        openItem = nil
        onExpansionChange(false)
        onVisibleContentChange()
    }

    func open(_ item: TabItem) {
        if item != openItem { endEditing() }
        cancelOpening()
        hasJustExpanded = false
        openItem = item
        anchorItem = item
        onVisibleContentChange()
    }

    /// Renvoie `true` si le point est dans la forme visible, donc si la languette doit recevoir les clics.
    @discardableResult
    func pointerMoved(to point: CGPoint, in size: CGSize) -> Bool {
        guard isExpanded else { return false }
        guard outline.path(in: CGRect(origin: .zero, size: size)).contains(point) else {
            cancelOpening()
            scheduleCollapse()
            return false
        }
        cancelCollapse()
        awaitsPointer = false
        hasNewPeriod = false
        // Épinglé, seul un clic change de volet.
        if !isPinned, !isEditing, !isDragging, let index = layout.index(at: point, in: size), TabItem.allCases[index] != openItem {
            let item = TabItem.allCases[index]
            if openItem == nil, anchorItem != item { anchorItem = item }
            scheduleOpening(item)
        } else {
            cancelOpening()
        }
        return true
    }

    private func scheduleCollapse() {
        guard !isPinned, !isEditing, !isDragging, !awaitsPointer, collapseTask == nil else { return }
        let delay = hasNewPeriod ? delays.collapseAfterPeriodChange : delays.collapse
        collapseTask = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            self?.collapse()
        }
    }

    private func cancelCollapse() {
        collapseTask?.cancel()
        collapseTask = nil
    }

    private func scheduleOpening(_ item: TabItem) {
        guard openTask?.item != item else { return }
        cancelOpening()
        let delay = hasJustExpanded ? delays.openAfterExpanding : delays.open
        openTask = (item, Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            self?.open(item)
        })
    }

    private func cancelOpening() {
        openTask?.task.cancel()
        openTask = nil
    }
}
