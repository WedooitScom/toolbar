import Foundation
import Testing
@testable import ToolbarKit

private func snapshot(_ models: [(String, Int)], period: UsagePeriod = .today) -> UsageSnapshot {
    let models = models.map { ModelUsage(name: $0.0, counts: TokenCounts(output: $0.1, cacheRead: 999)) }
    return UsageSnapshot(reports: [period: UsageReport(models: models)], fileCount: 1)
}

struct ModelShareTests {
    private func shares(_ models: [(String, Int)]) -> [ModelShare] { ModelShare.list(snapshot(models)[.today]) }

    @Test func topThreeModelsThenOthers() {
        let list = shares([("Opus 5.5", 60), ("Sonnet 5", 20), ("Haiku 4.5", 10), ("Fable 5", 7), ("Opus 5", 3)])
        #expect(list.map(\.name) == ["Opus 5.5", "Sonnet 5", "Haiku 4.5", "Autres"])
        #expect(list[0].share == 0.6)
        #expect(list[3].share == 0.1)
        #expect(list[3].counts.main == 10)
    }

    @Test func noOthersUpToThreeModels() {
        #expect(shares([("Opus 5.5", 1), ("Sonnet 5", 1), ("Haiku 4.5", 1)]).count == 3)
        #expect(shares([]).isEmpty)
    }

    @Test func zeroTotalHasNoShare() {
        #expect(shares([("Opus 5.5", 0)])[0].share == nil)
        #expect(Format.percent(nil) == "—")
    }

    @Test func displayedModelsNeverShareATint() {
        #expect(ModelShare.tints(for: ["Opus 5.5", "Sonnet 5", "Haiku 4.5"]) == [.violet, .coral, .green])
        #expect(ModelShare.tints(for: ["Sonnet 5", "Sonnet 5.5", "Opus 5.5"]) == [.coral, .violet, .green])
    }

    @Test(arguments: [(0.0, "0\u{202F}%"), (0.004, "< 1\u{202F}%"), (0.732, "73\u{202F}%"), (1, "100\u{202F}%")])
    func percent(share: Double, expected: String) {
        #expect(Format.percent(share) == expected)
    }
}

struct TabOutlineTests {
    private let size = CGSize(width: 354, height: 1000)
    private let layout = TabLayout(itemCount: 6, separators: [1, 3])

    private func contains(_ outline: TabOutline, _ x: CGFloat, _ y: CGFloat) -> Bool {
        outline.path(in: CGRect(origin: .zero, size: size)).contains(CGPoint(x: x, y: y))
    }

    /// Repliée derrière la vague, la languette n'a plus de largeur : ni surface ni ligne au bord de l'écran.
    @Test func withoutWidthThereIsNoOutline() {
        #expect(TabOutline(width: 0, height: 300).path(in: CGRect(origin: .zero, size: size)).isEmpty)
        #expect(TabOutline(width: -4, height: 300).path(in: CGRect(origin: .zero, size: size)).isEmpty)
    }

    @Test func expandedTabTouchesTheEdgeWithConcaveFlares() {
        let outline = layout.outline(openIndex: nil, drawerHeight: 130)
        let top = (size.height - layout.height) / 2
        for y in stride(from: top, through: top + layout.height, by: 5) { #expect(contains(outline, 353.9, y)) }
        // Raccord : plein contre le bord, vide juste à côté.
        #expect(contains(outline, 353.5, top - 8))
        #expect(!contains(outline, 345, top - 8))
        // Coin arrondi.
        #expect(!contains(outline, size.width - Theme.tabWidth + 2, top + 2))
        #expect(!contains(outline, 200, 500))
    }

    @Test func drawerJoinsTheTabAndLeavesTheRestClickable() {
        let outline = layout.outline(openIndex: 3, drawerHeight: 130)
        let cell = layout.cellFrame(3, in: size)
        let seam = size.width - Theme.tabWidth
        for x in stride(from: seam - Theme.drawerWidth + 2, to: size.width, by: 4) { #expect(contains(outline, x, cell.midY)) }
        // Raccord concave rempli, puis zone transparente au-dessus et au-dessous du volet.
        #expect(contains(outline, seam - 1, cell.midY - 65 - 5))
        #expect(!contains(outline, seam - 100, cell.midY - 65 - 5))
        #expect(!contains(outline, seam - 100, cell.midY + 65 + 5))
    }

    @Test func closedDrawerWaitsInFrontOfTheHoveredItem() {
        let closed = layout.outline(openIndex: nil, anchorIndex: 1, drawerHeight: 130)
        #expect(closed.drawerWidth == 0)
        #expect(closed.drawerOffset == layout.outline(openIndex: 1, drawerHeight: 130).drawerOffset)
    }

    @Test(arguments: 0..<6) func drawerStaysWithinTheTab(index: Int) {
        let outline = layout.outline(openIndex: index, drawerHeight: 160)
        #expect(abs(outline.drawerOffset) + 80 <= layout.height / 2)
        // Le volet reste en face de son élément : le pointeur y passe sans sortir de la forme.
        #expect(contains(outline, size.width - Theme.tabWidth - 20, layout.cellFrame(index, in: size).midY))
    }

    @Test(arguments: 0..<6) func tallDrawerCoversTheTabAndStaysOnScreen(index: Int) {
        for drawerHeight in [layout.height + 20, layout.height + 60, 700] {
            let outline = layout.outline(openIndex: index, drawerHeight: drawerHeight, availableHeight: size.height)
            let seam = size.width - Theme.tabWidth
            let top = size.height / 2 + outline.drawerOffset - drawerHeight / 2, bottom = top + drawerHeight
            #expect(top <= (size.height - layout.height) / 2 + 0.01 && bottom >= (size.height + layout.height) / 2 - 0.01)
            #expect(top >= Theme.screenMargin && bottom <= size.height - Theme.screenMargin)
            let box = outline.path(in: CGRect(origin: .zero, size: size)).boundingRect
            #expect(abs(box.minY - min(top, (size.height - layout.height) / 2 - Theme.edgeFlare)) < 0.5)
            // Tout le contenu du volet est dans la forme ; au-dessus de la languette, l'écran reste cliquable.
            for y in stride(from: top + Theme.drawerCorner, through: bottom - Theme.drawerCorner, by: 10) {
                #expect(contains(outline, seam - Theme.drawerWidth + 1, y))
                #expect(contains(outline, seam - 1, y))
            }
            if (size.height - layout.height) / 2 - top > 60 { #expect(!contains(outline, seam + 30, top + 10)) }
        }
    }

    /// Le reflet du verre suit tout le contour : son bord droit doit tomber hors de l'écran.
    @Test func rightSideIsDrawnBeyondTheScreen() {
        for outline in [BarLayout().outline, BarLayout(shape: .tab, hasDisc: true).outline, EdgeOutline(tab: layout.outline(openIndex: 2, drawerHeight: 130))] {
            #expect(outline.path(in: CGRect(origin: .zero, size: size)).boundingRect.maxX == size.width + Theme.edgeBleed)
        }
    }

    @Test func cellsMakeRoomForSeparators() {
        #expect(layout.cellFrame(1, in: size).maxY == layout.cellFrame(2, in: size).minY - Theme.separatorHeight)
        #expect(layout.cellFrame(2, in: size).maxY == layout.cellFrame(3, in: size).minY)
        let end = layout.cellFrame(5, in: size).maxY + Theme.gearHeight + Theme.tabPadding
        #expect(end == (size.height + layout.height) / 2)
    }

    @Test func layoutFindsCells() {
        let cell = layout.cellFrame(2, in: size)
        #expect(layout.index(at: CGPoint(x: cell.midX, y: cell.midY), in: size) == 2)
        #expect(layout.index(at: CGPoint(x: cell.minX - 5, y: cell.midY), in: size) == nil)
    }
}

@MainActor
struct TabModelTests {
    private let size = CGSize(width: 354, height: 1000)
    private let outside = CGPoint(x: 10, y: 10)
    private let model = TabModel(delays: .init(collapse: .milliseconds(40), collapseAfterPeriodChange: .milliseconds(40),
                                               open: .milliseconds(5), openAfterExpanding: .milliseconds(5)))

    init() { model.panel.usage = snapshot([("Opus 5.5", 3), ("Sonnet 5", 1)]) }

    private func center(_ index: Int) -> CGPoint {
        let frame = model.layout.cellFrame(index, in: size)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func hoverOpensThenLeavingCollapses() async throws {
        #expect(!model.pointerMoved(to: center(0), in: size))
        model.expand()
        #expect(model.pointerMoved(to: center(3), in: size))
        try await wait { model.openItem == .mail }
        #expect(!model.pointerMoved(to: outside, in: size))
        #expect(model.isExpanded)
        try await wait { !model.isExpanded }
        #expect(model.openItem == nil)
    }

    @Test func comingBackCancelsCollapse() async throws {
        model.expand()
        model.open(.claude)
        model.pointerMoved(to: outside, in: size)
        model.pointerMoved(to: center(0), in: size)
        try await Task.sleep(for: .milliseconds(120))
        #expect(model.isExpanded)
    }

    @Test func pinKeepsOpenAndIgnoresHover() async throws {
        model.expand()
        model.open(.mail)
        model.isPinned = true
        model.pointerMoved(to: center(0), in: size)
        model.pointerMoved(to: outside, in: size)
        try await Task.sleep(for: .milliseconds(120))
        #expect(model.isExpanded)
        #expect(model.openItem == .mail)
    }

    @Test func openingWithoutPointerStaysOpenUntilItVisits() async throws {
        model.expand(withPointer: false)
        model.pointerMoved(to: outside, in: size)
        try await Task.sleep(for: .milliseconds(120))
        #expect(model.isExpanded)
        model.pointerMoved(to: center(0), in: size)
        model.pointerMoved(to: outside, in: size)
        try await wait { !model.isExpanded }
    }

    @Test func pinningCancelsPendingCollapse() async throws {
        model.expand()
        model.pointerMoved(to: outside, in: size)
        model.isPinned = true
        try await Task.sleep(for: .milliseconds(120))
        #expect(model.isExpanded)
    }
}
