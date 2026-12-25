/// Une entrée de la pile. Les données viennent de `PanelState` et de `MusicModel`.
enum TabItem: CaseIterable, Identifiable, Sendable {
    case claude, weather, mail, agenda, music, clipboard, notes, tasks

    var id: Self { self }

    /// Indices suivis d'un séparateur : Claude est à part des autres services.
    static let separators = [0]
}
