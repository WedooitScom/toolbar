import SwiftUI

struct TabView: View {
    let model: TabModel
    let music: MusicModel
    let actions: PanelActions
    var clipboard: ClipboardStore?
    var shelf: ShelfStore?
    var notes: NotesModel?
    var tasks: TasksModel?
    /// nil : choisie selon macOS et les réglages d'accessibilité.
    var material: SurfaceMaterial?
    /// nil : celle des réglages.
    var appearance: GlassAppearance?
    @AppStorage(GlassAppearance.transparencyKey) private var transparency = GlassAppearance.defaultTransparency
    @AppStorage(GlassAppearance.tintKey) private var tintHex = ""
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private struct AnimationKey: Equatable {
        var outline: EdgeOutline
        var bar: BarLayout
        var openItem: TabItem?
        var period: UsagePeriod

        @MainActor init(_ model: TabModel) {
            (outline, bar) = (model.outline, model.bar.layout)
            // Volet fermé : son point de sortie se déplace sans animation.
            if outline.tab.drawerWidth == 0 { outline.tab.drawerOffset = 0 }
            openItem = model.openItem
            period = model.period
        }
    }

    var body: some View {
        let outline = model.outline
        let material = material ?? .preferred(reduceTransparency: reduceTransparency)
        let appearance = appearance ?? GlassAppearance(transparency: transparency, tint: GlassTint(hex: tintHex))
        let hasDarkText = material != .opaque && appearance.needsDarkText(increasedContrast: contrast == .increased)
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                GlassSurface(outline: outline, material: material, appearance: appearance)
                    // Trait seul : aucun verre au repos.
                    .opacity(model.isExpanded || model.bar.layout.shape != .line ? 1 : 0)
                EdgeBarView(bar: model.bar, music: music, isExpanded: model.isExpanded, size: size)
                ZStack {
                    stack(size)
                    if let item = model.openItem {
                        DrawerView(item: item, model: model, music: music, clipboard: clipboard, shelf: shelf, notes: notes, tasks: tasks, actions: actions)
                            .legibleOnGlass()
                            .shelfDrop(item == .shelf ? shelf : nil)
                            .frame(width: Theme.drawerWidth)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self, of: \.size.height) { model.drawerHeight = $0 }
                            .position(x: size.width - Theme.tabWidth - Theme.drawerWidth / 2,
                                      y: size.height / 2 + outline.tab.drawerOffset)
                            .id(item)
                            .transition(.opacity)
                    }
                }
                .clipShape(outline)
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(Theme.primary)
        .environment(\.colorScheme, hasDarkText ? .light : .dark)
        .focusEffectDisabled()
        .accessibilityAction(.escape) { model.collapse() }
        .animation(reduceMotion ? nil : Theme.animation,
                   value: AnimationKey(model))
    }

    private func stack(_ size: CGSize) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(TabItem.allCases.enumerated()), id: \.element) { index, item in
                GaugeView(item: item, panel: model.panel, music: music, clipboard: clipboard, shelf: shelf, notes: notes, tasks: tasks, isOpen: item == model.openItem) { model.open(item) }
                    .frame(width: Theme.tabWidth, height: Theme.cellHeight)
                    // Fichiers glissés sur la pastille : son volet s'ouvre tout de suite.
                    .shelfDrop(item == .shelf ? shelf : nil) { if $0, model.openItem != .shelf { model.open(.shelf) } }
                if TabItem.separators.contains(index) {
                    Capsule().fill(Theme.separator)
                        .frame(width: 24, height: 1)
                        .frame(height: Theme.separatorHeight)
                }
            }
            Button { actions.openSettings(nil) } label: {
                Image(systemName: "gearshape")
                    .font(Theme.symbol)
                    .frame(width: Theme.discDiameter, height: Theme.discDiameter)
                    .background { GlassChip(shape: .circle) }
                    .frame(width: Theme.tabWidth, height: Theme.gearHeight)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Réglages")
        }
        .legibleOnGlass()
        .position(x: size.width - Theme.tabWidth / 2, y: size.height / 2)
        .offset(x: model.isExpanded ? 0 : Theme.tabWidth / 2)
        .opacity(model.isExpanded ? 1 : 0)
        .allowsHitTesting(model.isExpanded)
        .accessibilityHidden(!model.isExpanded)
    }
}
