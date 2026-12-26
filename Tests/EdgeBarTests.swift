import AppKit
import SwiftUI
import Testing
@testable import ToolbarKit

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let canvas = CGSize(width: 354, height: 1000)

struct BarStateTests {
    private func limits(_ session: Double?, week: Double? = nil, resets: TimeInterval = 3600) -> SubscriptionLimits {
        SubscriptionLimits(session: session.map { .init(used: $0, resetsAt: t0.addingTimeInterval(resets)) },
                           week: week.map { .init(used: $0, resetsAt: t0.addingTimeInterval(86_400)) }, readAt: t0)
    }

    @Test func meetingComesBeforeLimitThenNormal() {
        #expect(BarState(limit: 90, minutes: 3).alert == .meeting(3))
        #expect(BarState(limit: 90).alert == .limit(90))
        #expect(BarState().alert == nil)
        #expect(BarState(limit: 90, minutes: 3).alert?.item == .agenda)
        #expect(BarState(limit: 90).alert?.item == .claude)
    }

    @Test func limitStartsAtTheThreshold() {
        func value(_ limits: SubscriptionLimits?, _ threshold: Int = 80, after: TimeInterval = 0) -> Int? {
            BarState.limit(limits, threshold: threshold, now: t0.addingTimeInterval(after))
        }
        #expect(value(nil) == nil)
        #expect(value(limits(79)) == nil)
        #expect(value(limits(79.9)) == nil)
        #expect(value(limits(80)) == 80)
        #expect(value(limits(60), 55) == 60)
        // 7 jours : la plus haute des deux compte.
        #expect(value(limits(10, week: 91.7)) == 91)
        #expect(value(limits(95, week: 91)) == 95)
        // Fenêtre de 5 heures réinitialisée : son pourcentage ne vaut plus.
        #expect(value(limits(95, week: 20), after: 3601) == nil)
        #expect(value(limits(95, week: 85), after: 3601) == 85)
    }

    @Test func unknownSettingsFallBackToDefaults() {
        let defaults = MemoryDefaults()
        #expect(BarSettings(defaults: defaults) == BarSettings())
        defaults.set("cercle", forKey: BarSettings.shapeKey)
        defaults.set(3, forKey: BarSettings.sizeKey)
        defaults.set("aveuglant", forKey: BarSettings.glowKey)
        defaults.set("oui", forKey: BarSettings.discKey)
        defaults.set(7, forKey: BarSettings.leadKey)
        #expect(BarSettings(defaults: defaults) == BarSettings())
        defaults.set("line", forKey: BarSettings.shapeKey)
        defaults.set("large", forKey: BarSettings.sizeKey)
        defaults.set("vivid", forKey: BarSettings.glowKey)
        defaults.set(false, forKey: BarSettings.discKey)
        defaults.set(30, forKey: BarSettings.leadKey)
        let settings = BarSettings(defaults: defaults)
        #expect(settings.shape == .line && settings.size == .large && settings.glow == .vivid && !settings.showsDisc && settings.lead == 30)
    }
}

struct BarLayoutTests {
    private static let all: [BarLayout] = BarShape.allCases.flatMap { shape in
        BarSize.allCases.flatMap { size in
            BarGlow.allCases.flatMap { glow in
                [nil, TabItem.claude].flatMap { item in [false, true].map { BarLayout(shape: shape, size: size, glow: glow, alertItem: item, hasDisc: $0) } }
            }
        }
    }

    private func size(_ shape: BarShape, _ size: BarSize = .medium, glow: BarGlow = .discreet, alert: Bool = false, disc: Bool = false) -> CGSize {
        BarLayout(shape: shape, size: size, glow: glow, alertItem: alert ? .agenda : nil, hasDisc: disc).bodySize
    }

    @Test func dimensions() {
        #expect(size(.wave) == CGSize(width: 7, height: 108))
        #expect(size(.wave, .small, disc: true) == CGSize(width: 36, height: 112))
        #expect(size(.wave, disc: true) == CGSize(width: 36, height: 122))
        #expect(size(.wave, alert: true) == CGSize(width: 36, height: 158))
        #expect(size(.wave, alert: true, disc: true) == CGSize(width: 38, height: 160))
        #expect(size(.wave, .large, alert: true, disc: true) == CGSize(width: 38, height: 200))
        #expect(size(.tab) == CGSize(width: 10, height: 86))
        #expect(size(.tab, disc: true) == CGSize(width: 36, height: 86))
        #expect(size(.tab, .small, alert: true) == CGSize(width: 31, height: 92))
        #expect(size(.tab, .small, alert: true, disc: true) == CGSize(width: 36, height: 100))
        #expect(BarLayout(size: .large).lightLength == 100)
        #expect(BarLayout(size: .large, alertItem: .claude).lightLength == 150)
    }

    @Test func glowWidensTheBarAtRest() {
        #expect(BarGlow.allCases.map { size(.wave, .large, glow: $0) } == [CGSize(width: 7, height: 136), CGSize(width: 12, height: 144), CGSize(width: 15, height: 152)])
        #expect(BarGlow.allCases.map { size(.tab, .large, glow: $0) } == [CGSize(width: 10, height: 114), CGSize(width: 12, height: 116), CGSize(width: 14, height: 118)])
        #expect(BarGlow.allCases.map { size(.line, .large, glow: $0) } == [CGSize(width: 5, height: 100), CGSize(width: 6, height: 100), CGSize(width: 6.5, height: 100)])
        #expect(BarGlow.allCases.map { BarLayout(glow: $0).lightWidth } == [3, 4, 4.5])
        // Le halo du repos reste plus léger que celui des alertes.
        #expect(BarGlow.allCases.allSatisfy { $0.halo < 1 })
    }

    @Test(arguments: all.filter { $0.alertItem != nil }) func glowLeavesAlertsUnchanged(layout: BarLayout) {
        var discreet = layout
        discreet.glow = .discreet
        #expect(layout.lightWidth == 3)
        #expect(layout.bodySize == discreet.bodySize && layout.light == discreet.light && layout.outline == discreet.outline)
        #expect(layout.discCenter(in: canvas) == discreet.discCenter(in: canvas) && layout.textCenter(in: canvas) == discreet.textCenter(in: canvas))
    }

    /// La largeur suit la transition avec le reste de la lumière.
    @Test func lightWidthIsAnimatable() {
        var light = BarLayout(glow: .vivid).light
        light.animatableData = BarLayout(alertItem: .claude).light.animatableData
        #expect(light == BarLayout(alertItem: .claude).light)
    }

    /// Lumière à l'écran, à la bonne longueur, et dans le verre sauf aux pointes de la vague au repos.
    @Test(arguments: all) func lightStaysOnScreen(layout: BarLayout) {
        let rect = CGRect(origin: .zero, size: canvas)
        let line = layout.light.path(in: rect)
        #expect(line.boundingRect.maxX + layout.lightWidth / 2 <= canvas.width)
        #expect(abs(line.boundingRect.midY - canvas.height / 2) < 0.01)
        #expect(line.boundingRect.height + layout.lightWidth <= layout.lightLength + 0.01)
        #expect(line.boundingRect.height > layout.lightLength * 0.75)
        guard layout.shape != .line else { return }
        let glass = layout.outline.path(in: rect)
        #expect(glass.contains(CGPoint(x: line.boundingRect.minX, y: canvas.height / 2)))
    }

    /// Le disque tient dans la forme et ne touche pas la lumière.
    @Test(arguments: all.filter(\.hasDisc)) func discFitsInTheShape(layout: BarLayout) {
        let center = layout.discCenter(in: canvas), radius = BarLayout.discDiameter / 2
        let shape = layout.visiblePath(in: canvas)
        let light = layout.light.path(in: CGRect(origin: .zero, size: canvas)).strokedPath(StrokeStyle(lineWidth: layout.lightWidth, lineCap: .round))
        // `Path.contains` approche les cercles par des segments, à une fraction de point près.
        for degrees in stride(from: 0.0, to: 360, by: 15) {
            let point = CGPoint(x: center.x + cos(degrees * .pi / 180) * (radius - 0.6), y: center.y + sin(degrees * .pi / 180) * (radius - 0.6))
            #expect(shape.contains(point) && point.x < canvas.width, "\(degrees)°")
            #expect(!light.contains(point), "\(degrees)°")
        }
    }

    @Test(arguments: all) func hoverZoneIsTheBandAndTheShape(layout: BarLayout) {
        let band = layout.band(in: canvas)
        let height: CGFloat = switch layout.size { case .small: 180; case .medium: 260; case .large: 360 }
        #expect(band == CGRect(x: 348, y: 500 - height / 2, width: 6, height: height))
        #expect(layout.isHovered(at: CGPoint(x: 349, y: band.minY + 1), in: canvas))
        #expect(!layout.isHovered(at: CGPoint(x: 347, y: band.minY + 1), in: canvas))
        #expect(!layout.isHovered(at: CGPoint(x: 349, y: band.minY - 1), in: canvas))
        // Coins vides du rectangle de la forme : ils laissent passer les clics.
        let box = layout.visiblePath(in: canvas).boundingRect
        if box.minX < canvas.width - 10 {
            #expect(!layout.isHovered(at: CGPoint(x: box.minX + 1, y: box.minY + 1), in: canvas))
            #expect(!layout.isHovered(at: CGPoint(x: box.minX + 1, y: box.maxY - 1), in: canvas))
        }
        if layout.shape != .line { #expect(layout.isHovered(at: CGPoint(x: box.minX + 1, y: 500), in: canvas)) }
        // Écran très bas : la bande ne le dépasse pas.
        #expect(layout.band(in: CGSize(width: 354, height: 150)).height == 150)
    }

    @Test func targetDependsOnThePoint() {
        let both = BarLayout(alertItem: .agenda, hasDisc: true)
        #expect(both.target(at: both.discCenter(in: canvas), in: canvas) == .music)
        #expect(both.target(at: both.textCenter(in: canvas), in: canvas) == .agenda)
        #expect(both.target(at: nil, in: canvas) == .agenda)
        let disc = BarLayout(hasDisc: true)
        #expect(disc.target(at: disc.discCenter(in: canvas), in: canvas) == .music)
        #expect(disc.target(at: CGPoint(x: 353, y: 400), in: canvas) == nil)
        #expect(BarLayout(alertItem: .claude).target(at: CGPoint(x: 353, y: 400), in: canvas) == .claude)
    }

    /// Pendant le déploiement, la forme réunit la vague qui s'aplatit et la languette qui s'élargit.
    @Test func transitionIsTheUnionOfBothShapes() {
        let rect = CGRect(origin: .zero, size: canvas)
        let outline = EdgeOutline(tab: TabOutline(width: 20, height: 300), wave: WaveOutline(width: 30, height: 120, swell: 1))
        #expect(outline.path(in: rect).contains(CGPoint(x: 354 - 28, y: 500)))
        #expect(outline.path(in: rect).contains(CGPoint(x: 354 - 18, y: 400)))
        #expect(!outline.path(in: rect).contains(CGPoint(x: 354 - 28, y: 400)))
        #expect(EdgeOutline(tab: TabOutline(width: 0, height: 300)).path(in: rect).isEmpty)
    }
}

@MainActor
final class EdgeBarModelTests {
    var now = t0
    let defaults = MemoryDefaults()

    private func bar() -> EdgeBarModel { EdgeBarModel(defaults: defaults) { [unowned self] in now } }

    private func event(_ id: String?, in minutes: Double, allDay: Bool = false, video: Bool = false) -> AgendaEvent {
        let start = t0.addingTimeInterval(minutes * 60)
        return AgendaEvent(title: "Point fictif", start: start, end: start.addingTimeInterval(1800), isAllDay: allDay,
                           meeting: video ? URL(string: "https://meet.google.com/abc-defg-hij") : nil, id: id)
    }

    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    @Test func meetingWindowAndTimer() {
        let bar = bar()
        bar.update(events: [event("a", in: 60)])
        #expect(bar.meeting == nil && bar.wakeAt == at(45))
        now = at(45)
        bar.reload()
        #expect(bar.state.alert == .meeting(15) && bar.wakeAt == at(46))
        now = at(45.5)
        bar.reload()
        #expect(bar.state.alert == .meeting(15) && bar.wakeAt == at(46))
        now = at(59.2)
        bar.reload()
        #expect(bar.state.alert == .meeting(1) && bar.wakeAt == at(60))
        // Commencée : 0 jusqu'à la fin de la fenêtre, sans réveil intermédiaire.
        now = at(60)
        bar.reload()
        #expect(bar.state.alert == .meeting(0) && bar.wakeAt == at(65))
        now = at(65)
        bar.reload()
        #expect(bar.state.alert == nil && bar.wakeAt == nil)
        bar.stop()
    }

    @Test func leadAndSwitchAreIndependentOfReminders() {
        let bar = bar()
        defaults.set(false, forKey: ReminderPlan.enabledKey)
        bar.update(events: [event("a", in: 20)])
        #expect(bar.wakeAt == at(5))
        defaults.set(30, forKey: BarSettings.leadKey)
        bar.reload()
        #expect(bar.state.alert == .meeting(20))
        defaults.set(false, forKey: BarSettings.meetingKey)
        bar.reload()
        #expect(bar.state.alert == nil && bar.wakeAt == nil)
        bar.stop()
    }

    @Test func skipsTheSameEventsAsReminders() {
        let bar = bar()
        bar.update(events: [event(nil, in: 5), event("journée", in: 5, allDay: true)])
        #expect(bar.meeting == nil && bar.wakeAt == nil)
        defaults.set(true, forKey: ReminderPlan.videoOnlyKey)
        bar.update(events: [event("a", in: 5), event("b", in: 9, video: true)])
        #expect(bar.state.alert == .meeting(9))
        bar.stop()
    }

    @Test func nearestStartWinsAndSwitchesHalfway() {
        let bar = bar()
        bar.update(events: [event("a", in: 0), event("b", in: 4)])
        now = at(1.5)
        bar.reload()
        #expect(bar.state.alert == .meeting(0))
        // Bascule à mi-chemin des deux débuts, et pas à la prochaine minute de la seconde.
        #expect(bar.wakeAt == at(2))
        now = at(2)
        bar.reload()
        #expect(bar.state.alert == .meeting(2))
        bar.stop()
    }

    @Test func dismissedMeetingStaysOffUnlessMoved() {
        let bar = bar()
        let first = event("a", in: 10), second = event("b", in: 12)
        defaults.set(["vieux|\(Int(t0.timeIntervalSince1970) - 90_000)", "récent|\(Int(t0.timeIntervalSince1970) - 60)"], forKey: EdgeBarModel.dismissedKey)
        bar.update(events: [first, second])
        #expect(bar.state.alert == .meeting(10))
        bar.dismiss(ReminderPlan.key(first)!)
        #expect(bar.state.alert == .meeting(12))
        #expect(defaults.stringArray(forKey: EdgeBarModel.dismissedKey) == [ReminderPlan.key(first)!, "récent|\(Int(t0.timeIntervalSince1970) - 60)"])
        // Relance de l'app : toujours éteint. Événement déplacé : de nouveau signalé.
        let again = self.bar()
        again.update(events: [first])
        #expect(again.meeting == nil)
        again.update(events: [event("a", in: 11)])
        #expect(again.state.alert == .meeting(11))
        bar.stop()
        again.stop()
    }

    @Test func wakeFromSleepAndClockChangesRecompute() {
        let bar = bar()
        bar.observeSystem()
        bar.update(events: [event("a", in: 60)])
        now = at(50)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(bar.state.alert == .meeting(10))
        now = at(58)
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        #expect(bar.state.alert == .meeting(2))
        now = at(59)
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        #expect(bar.state.alert == .meeting(1))
        defaults.set(false, forKey: BarSettings.meetingKey)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        #expect(bar.state.alert == nil)
        bar.stop()
        defaults.set(true, forKey: BarSettings.meetingKey)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        #expect(bar.state.alert == nil)
    }

    @Test func realTimerFiresWithoutPolling() async throws {
        let bar = EdgeBarModel(defaults: defaults)
        defaults.set(5, forKey: BarSettings.leadKey)
        bar.reload()
        let start = Date.now.addingTimeInterval(300.4)
        bar.update(events: [AgendaEvent(title: "Bientôt", start: start, end: start.addingTimeInterval(600), isAllDay: false, id: "x")])
        #expect(bar.meeting == nil)
        for _ in 0..<200 where bar.meeting == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(bar.state.alert == .meeting(5))
        bar.stop()
    }

    @Test func limitFollowsThresholdAndSwitchWithoutAlerts() {
        let bar = bar()
        for kind in LimitAlerts.Kind.allCases { defaults.set(false, forKey: kind.enabledKey) }
        bar.update(limits: SubscriptionLimits(session: .init(used: 82, resetsAt: at(60)), readAt: t0))
        #expect(bar.state.alert == .limit(82))
        defaults.set(90, forKey: LimitAlerts.thresholdKey)
        bar.reload()
        #expect(bar.state.alert == nil)
        // Seuil hors bornes : ramené entre 50 et 95, comme les alertes.
        defaults.set(10, forKey: LimitAlerts.thresholdKey)
        bar.reload()
        #expect(bar.state.alert == .limit(82))
        defaults.set(false, forKey: BarSettings.limitKey)
        bar.reload()
        #expect(bar.state.alert == nil)
    }

    @Test func voiceOverReadsTheState() {
        let bar = bar()
        #expect(bar.accessibilityLabel == "Déployer la languette Toolbar")
        bar.update(limits: SubscriptionLimits(session: .init(used: 82, resetsAt: at(60)), readAt: t0))
        bar.update(events: [event("a", in: 12)])
        bar.isMusicPlaying = { true }
        #expect(bar.accessibilityLabel == "Déployer la languette Toolbar, réunion dans 12 min, limite Claude à 82 %, musique en lecture")
        bar.stop()
    }
}

@MainActor
struct BarHoverTests {
    private final class Pointer { var point = CGPoint(x: 353, y: 400) }

    private let pointer = Pointer()
    private let model: TabModel
    private let bar: EdgeBarModel

    init() {
        bar = EdgeBarModel(defaults: MemoryDefaults()) { t0 }
        model = TabModel(delays: .init(collapse: .milliseconds(20), collapseAfterPeriodChange: .milliseconds(20), open: .milliseconds(5),
                                       expand: .milliseconds(40), openAfterExpanding: .milliseconds(5)), bar: bar)
    }

    private func hover() { model.hoverBar(in: canvas) { [pointer] in pointer.point } }

    private func nearLimit() {
        bar.update(limits: SubscriptionLimits(session: .init(used: 90, resetsAt: t0.addingTimeInterval(60)), readAt: t0))
    }

    @Test func defaultDelayIsSixtyMilliseconds() { #expect(TabModel.Delays().expand == .milliseconds(60)) }

    @Test func opensOnlyAfterTheDelay() async throws {
        hover()
        #expect(!model.isExpanded)
        for _ in 0..<100 where !model.isExpanded { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.isExpanded && model.openItem == nil)
    }

    @Test func leavingCancels() async throws {
        hover()
        pointer.point = CGPoint(x: 200, y: 400)
        hover()
        try await Task.sleep(for: .milliseconds(100))
        #expect(!model.isExpanded)
        // Sortie sans aucun événement : la position est relue à la fin du délai.
        pointer.point = CGPoint(x: 353, y: 400)
        hover()
        pointer.point = CGPoint(x: 200, y: 400)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!model.isExpanded)
    }

    @Test func pressedButtonDoesNotOpen() async throws {
        model.isMouseButtonDown = { true }
        hover()
        try await Task.sleep(for: .milliseconds(100))
        #expect(!model.isExpanded)
        // Enfoncé pendant le délai : pas d'ouverture non plus.
        model.isMouseButtonDown = { false }
        hover()
        model.isMouseButtonDown = { true }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!model.isExpanded)
    }

    @Test func clickAndVoiceOverOpenAtOnce() {
        nearLimit()
        model.pressBar(at: pointer.point, in: canvas)
        #expect(model.isExpanded && model.openItem == .claude)
        model.collapse()
        model.pressBar(at: nil, in: canvas)
        #expect(model.isExpanded && model.openItem == .claude)
    }

    /// Le volet est choisi avant que la position du pointeur ne soit relue ; la pastille sous lui attend.
    @Test func chosenPanelIgnoresTheItemUnderThePointer() async throws {
        nearLimit()
        func center(_ item: TabItem) -> CGPoint {
            let frame = model.layout.cellFrame(TabItem.allCases.firstIndex(of: item)!, in: canvas)
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        var seen: TabItem?
        model.onExpansionChange = { [unowned model] in
            guard $0 else { return }
            seen = model.openItem
            model.pointerMoved(to: center(.agenda), in: canvas)
        }
        model.pressBar(at: pointer.point, in: canvas)
        #expect(seen == .claude)
        model.pointerMoved(to: CGPoint(x: center(.agenda).x + 3, y: center(.agenda).y), in: canvas)
        try await Task.sleep(for: .milliseconds(60))
        #expect(model.openItem == .claude)
        // Après une autre pastille, elle répond de nouveau.
        model.pointerMoved(to: center(.music), in: canvas)
        for _ in 0..<100 where model.openItem != .music { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.openItem == .music)
        model.pointerMoved(to: center(.agenda), in: canvas)
        for _ in 0..<100 where model.openItem != .agenda { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.openItem == .agenda)
        // Un clic sur la pastille ignorée marche tout de suite.
        model.collapse()
        model.pressBar(at: pointer.point, in: canvas)
        model.open(.agenda)
        #expect(model.openItem == .agenda)
    }

    @Test func musicOpensFromTheDisc() {
        bar.isMusicPlaying = { true }
        nearLimit()
        model.pressBar(at: bar.layout.discCenter(in: canvas), in: canvas)
        #expect(model.openItem == .music)
    }

    @Test func acknowledgingTheReminderTurnsTheBarOff() throws {
        let event = AgendaEvent(title: "Point fictif", start: t0.addingTimeInterval(300), end: t0.addingTimeInterval(900), isAllDay: false, id: "a")
        bar.update(events: [event])
        #expect(bar.state.alert == .meeting(5))
        let reminder = MeetingReminder(event: event, key: try #require(ReminderPlan.key(event)), ends: t0.addingTimeInterval(600))
        // Fin automatique du rappel : la barre reste bleue.
        model.show(reminder)
        model.endReminder(reminder.key)
        #expect(!model.isExpanded && bar.state.alert == .meeting(5))
        model.show(reminder)
        model.acknowledge(reminder)
        #expect(!model.isExpanded && bar.state.alert == nil)
        bar.stop()
    }
}

@MainActor
struct DiscTests {
    @Test func spinsInCoreAnimationOnlyWhenAsked() {
        let view = DiscView()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        #expect(view.disc.animation(forKey: DiscView.animationKey) == nil)
        view.isSpinning = true
        let rotation = view.disc.animation(forKey: DiscView.animationKey) as? CABasicAnimation
        #expect(rotation?.keyPath == "transform.rotation.z" && rotation?.duration == 6 && rotation?.repeatCount == .infinity)
        view.isSpinning = false
        #expect(view.disc.animation(forKey: DiscView.animationKey) == nil)
    }

    /// Le serveur de rendu fait avancer l'angle, sans que l'app ne redessine.
    @Test func rotationReallyAdvances() async throws {
        let view = DiscView()
        let window = EdgePanel()
        window.contentView = view
        window.setFrame(CGRect(x: 0, y: 0, width: 23, height: 23), display: true)
        window.alphaValue = 0
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        view.isSpinning = true
        func angle() -> Double { view.disc.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double ?? 0 }
        for _ in 0..<100 where angle() == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let first = angle()
        try await Task.sleep(for: .milliseconds(100))
        #expect(first != 0 && angle() != first)
    }

    @Test func coverIsPiercedAndTheDefaultDiscIsNot() throws {
        let cover = NSImage(size: NSSize(width: 100, height: 60), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        let pierced = NSBitmapImageRep(cgImage: try #require(DiscView.render(cover)))
        let neutral = NSBitmapImageRep(cgImage: try #require(DiscView.render(nil)))
        let middle = pierced.pixelsWide / 2
        #expect(pierced.colorAt(x: middle, y: middle)?.alphaComponent == 0)
        #expect(pierced.colorAt(x: 1, y: 1)?.alphaComponent == 0)
        #expect((pierced.colorAt(x: middle, y: middle / 2)?.redComponent ?? 0) > 0.8)
        #expect(neutral.colorAt(x: middle, y: middle)?.alphaComponent == 1)
    }
}

/// Vraies fenêtres, affichées moins d'une seconde : à activer par `TEST_RUNNER_EDGE_WINDOW_CHECK=1`. Aucun clic.
@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["EDGE_WINDOW_CHECK"] != nil), arguments: BarShape.allCases, BarGlow.allCases)
func windowServerFollowsTheShape(shape: BarShape, glow: BarGlow) async throws {
    _ = NSApplication.shared
    let defaults = MemoryDefaults()
    defaults.set(shape.rawValue, forKey: BarSettings.shapeKey)
    defaults.set(glow.rawValue, forKey: BarSettings.glowKey)
    let model = TabModel(bar: EdgeBarModel(defaults: defaults) { t0 })
    let music = MusicModel(favorites: RadioFavorites(defaults: defaults), speaker: SpeakerModel { KefClient(host: "enceinte.test", send: FakeSpeaker.send(state: "stopped")) },
                           player: FakePlayer(), lastfm: LastFMTests.model(credentials: nil), defaults: defaults)
    let controller = TabController(model: model, music: music, actions: PanelActions())
    model.isMouseButtonDown = { true }
    controller.isVisible = true
    defer { controller.isVisible = false }
    let (band, form) = controller.triggerWindows
    func check(_ name: String) {
        let frame = controller.canvasWindow.frame, layout = model.bar.layout
        let own = [band.windowNumber, form.windowNumber]
        var wrong: [CGPoint] = [], inside = 0
        for x in stride(from: 300.5, to: 354, by: 4) {
            for y in stride(from: frame.height / 2 - 200.5, to: frame.height / 2 + 200, by: 8) {
                let point = CGPoint(x: x, y: y)
                let hit = own.contains(NSWindow.windowNumber(at: CGPoint(x: frame.minX + x, y: frame.maxY - y), belowWindowWithWindowNumber: 0))
                let isHovered = layout.isHovered(at: point, in: frame.size)
                if hit { inside += 1 }
                if hit != isHovered { wrong.append(point) }
            }
        }
        // Les points à cheval sur le contour (lissage) peuvent différer.
        let edge = wrong.filter { point in
            let around = [(-1, 0), (1, 0), (0, -1), (0, 1)].map { layout.isHovered(at: CGPoint(x: point.x + $0.0, y: point.y + $0.1), in: frame.size) }
            return Set(around).count == 1
        }
        print("FENÊTRES \(shape.rawValue) \(glow.rawValue) \(name) : \(inside) points reçus, \(wrong.count) écarts dont \(edge.count) hors contour")
        #expect(inside > 0 && edge.isEmpty)
    }
    try await Task.sleep(for: .milliseconds(120))
    check("repos")
    model.bar.update(limits: SubscriptionLimits(session: .init(used: 90, resetsAt: t0.addingTimeInterval(60)), readAt: t0))
    try await Task.sleep(for: .milliseconds(120))
    check("limite")
    #expect(controller.barLabel == "Déployer la languette Toolbar, limite Claude à 90 %")
}
