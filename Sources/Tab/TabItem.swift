/// Une entrée de la pile. Les données viennent de `PanelState` et de `MusicModel`.
enum TabItem: CaseIterable, Identifiable, Sendable {
    case claude, codex, weather, mail, agenda, music, clipboard, shelf, notes, tasks

    var id: Self { self }

    /// Indices suivis d'un séparateur : Claude et ChatGPT sont à part des autres services.
    static let separators = [1]
}
