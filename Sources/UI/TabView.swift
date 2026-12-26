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
        var outline: TabOutline
        var openItem: TabItem?
        var period: UsagePeriod

        @MainActor init(_ model: TabModel) {
            outline = model.outline
            // Volet fermé : son point de sortie se déplace sans animation.
            if outline.drawerWidth == 0 { outline.drawerOffset = 0 }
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
                ZStack {
                    dot(size)
                    stack(size)
                    if let item = model.openItem {
                        DrawerView(item: item, model: model, music: music, clipboard: clipboard, shelf: shelf, notes: notes, tasks: tasks, actions: actions)
                            .legibleOnGlass()
                            .shelfDrop(item == .shelf ? shelf : nil)
                            .frame(width: Theme.drawerWidth)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self, of: \.size.height) { model.drawerHeight = $0 }
                            .position(x: size.width - Theme.tabWidth - Theme.drawerWidth / 2,
                                      y: size.height / 2 + outline.drawerOffset)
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

    private func dot(_ size: CGSize) -> some View {
        Circle()
            .fill(Theme.primary)
            .frame(width: Theme.dotDiameter, height: Theme.dotDiameter)
            .position(x: size.width - Theme.notchSize.width / 2, y: size.height / 2)
            .opacity(model.isExpanded ? 0 : 1)
            .accessibilityHidden(true)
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
            Button(action: actions.openSettings) {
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
