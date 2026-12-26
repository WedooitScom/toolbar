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
        /// Barre survolée : évite un déploiement au simple passage du pointeur.
        var expand = Duration.milliseconds(60)
        /// Laisse voir la languette avant que le volet ne sorte.
        var openAfterExpanding = Duration.milliseconds(350)
    }

    var panel = PanelState() { didSet { bar.update(limits: panel.limits.limits) } }
    /// Barre lumineuse, visible quand la languette est repliée.
    let bar: EdgeBarModel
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
    /// Bouton de souris enfoncé : le survol n'ouvre pas, pour ne pas gêner une barre de défilement au bord de l'écran.
    @ObservationIgnored var isMouseButtonDown: () -> Bool = { false }
    @ObservationIgnored private let delays: Delays
    @ObservationIgnored private var hasNewPeriod = false
    @ObservationIgnored private var hasJustExpanded = false
    /// Ouverture sans pointeur (VoiceOver) : pas de repli tant qu'il n'est pas entré dans la forme.
    @ObservationIgnored private var awaitsPointer = false
    @ObservationIgnored private var collapseTask: Task<Void, Never>?
    @ObservationIgnored private var expandTask: Task<Void, Never>?
    /// Déployée sur un volet choisi : la pastille qui se trouve alors sous le pointeur est ignorée
    /// tant qu'il n'est pas passé sur une autre.
    @ObservationIgnored private var needsHeldItem = false
    @ObservationIgnored private var heldItem: TabItem?
    @ObservationIgnored private var openTask: (item: TabItem, task: Task<Void, Never>)?

    init(delays: Delays = Delays(), bar: EdgeBarModel = EdgeBarModel()) {
        (self.delays, self.bar) = (delays, bar)
    }

    let layout = TabLayout(itemCount: TabItem.allCases.count, separators: TabItem.separators)

    var outline: EdgeOutline {
        var outline = bar.layout.outline
        guard isExpanded else { return outline }
        outline.wave.width = 0
        outline.tab = layout.outline(openIndex: Self.index(openItem), anchorIndex: Self.index(anchorItem),
                                     drawerHeight: drawerHeight, availableHeight: availableHeight)
        return outline
    }

    private static func index(_ item: TabItem?) -> Int? { item.flatMap(TabItem.allCases.firstIndex) }

    /// `item` : volet ouvert d'emblée, posé avant que la position du pointeur ne soit relue.
    func expand(withPointer: Bool = true, opening item: TabItem? = nil) {
        guard !isExpanded else { return }
        cancelExpanding()
        awaitsPointer = !withPointer
        if let item { (openItem, anchorItem) = (item, item) }
        (needsHeldItem, heldItem) = (item != nil, nil)
        isExpanded = true
        hasJustExpanded = true
        onExpansionChange(true)
        onVisibleContentChange()
    }

    // MARK: - Barre

    /// Pointeur entré, déplacé ou sorti. `location` est relue à la fin du délai : la sortie peut n'avoir rien signalé.
    func hoverBar(in size: CGSize, location: @escaping () -> CGPoint) {
        guard !isExpanded, !isMouseButtonDown(), bar.layout.isHovered(at: location(), in: size) else { return cancelExpanding() }
        guard expandTask == nil else { return }
        let delay = delays.expand
        expandTask = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil, let self else { return }
            expandTask = nil
            let point = location()
            guard !isMouseButtonDown(), bar.layout.isHovered(at: point, in: size) else { return }
            pressBar(at: point, in: size)
        }
    }

    /// Clic, survol confirmé ou, sans `point`, VoiceOver : déploie sur le volet désigné.
    func pressBar(at point: CGPoint?, in size: CGSize) {
        expand(withPointer: point != nil, opening: bar.layout.target(at: point, in: size))
    }

    private func cancelExpanding() {
        expandTask?.cancel()
        expandTask = nil
    }

    /// « Ignorer » ou « Rejoindre » sur le rappel : la barre ne signale plus cette réunion.
    func acknowledge(_ reminder: MeetingReminder) {
        bar.dismiss(reminder.key)
        endReminder(reminder.key)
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
        (needsHeldItem, heldItem) = (false, nil)
        openItem = item
        anchorItem = item
        onVisibleContentChange()
    }

    /// Renvoie `true` si le point est dans la forme visible, donc si la languette doit recevoir les clics.
    @discardableResult
    func pointerMoved(to point: CGPoint, in size: CGSize) -> Bool {
        guard isExpanded else { return false }
        let hovered = layout.index(at: point, in: size).map { TabItem.allCases[$0] }
        if needsHeldItem { (needsHeldItem, heldItem) = (false, hovered) }
        guard outline.path(in: CGRect(origin: .zero, size: size)).contains(point) else {
            cancelOpening()
            scheduleCollapse()
            return false
        }
        cancelCollapse()
        awaitsPointer = false
        hasNewPeriod = false
        if hovered != nil, hovered != heldItem { heldItem = nil }
        // Épinglé, seul un clic change de volet.
        if !isPinned, !isEditing, !isDragging, let item = hovered, item != openItem, item != heldItem {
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
