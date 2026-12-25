import AppKit
import Foundation
import Testing
@testable import ToolbarKit

/// Centre de notifications simulé : aucun essai n'envoie de vraie notification.
@MainActor
final class FakeNotifier: Notifier {
    struct Post: Equatable {
        var id: String
        var title: String
        var target: NotificationTarget
        var at: Date?
    }
    var state = NotificationPermission.notDetermined
    var grants = true
    var requests = 0
    var posted: [Post] = []
    var cancelled: [String] = []

    func permission() async -> NotificationPermission { state }
    func requestPermission() async -> Bool {
        requests += 1
        state = grants ? .authorized : .denied
        return grants
    }
    func post(id: String, title: String, body: String, target: NotificationTarget, at date: Date?) {
        posted.append(Post(id: id, title: title, target: target, at: date))
    }
    func cancel(ids: [String]) { cancelled += ids }
}

@MainActor
struct LimitAlertsTests {
    let notifier = FakeNotifier()
    let defaults = MemoryDefaults()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var alerts: LimitAlerts { LimitAlerts(notifier: notifier, defaults: defaults) }

    private func limits(session: Double?, resets: TimeInterval? = 3600, week: Double? = nil, at: Date? = nil) -> SubscriptionLimits {
        let readAt = at ?? now
        return SubscriptionLimits(session: session.map { .init(used: $0, resetsAt: resets.map(readAt.addingTimeInterval)) },
                                  week: week.map { .init(used: $0, resetsAt: readAt.addingTimeInterval(86_400)) }, readAt: readAt)
    }

    @Test func alertsOncePerWindowAndSchedulesReset() {
        let alerts = alerts
        alerts.update(limits(session: 79), isAuthorized: true, now: now)
        #expect(notifier.posted.isEmpty)
        alerts.update(limits(session: 80), isAuthorized: true, now: now)
        #expect(notifier.posted.map(\.id) == ["limit-threshold-session", "limit-reset-session"])
        #expect(notifier.posted[0].at == nil)
        #expect(notifier.posted[1].at == now.addingTimeInterval(3600))
        #expect(notifier.posted.allSatisfy { $0.target == .claude })
        // Même fenêtre, lue une minute plus tard et à la minute près : aucune seconde alerte.
        alerts.update(limits(session: 95, resets: 3600 - 60, at: now.addingTimeInterval(60)), isAuthorized: true, now: now.addingTimeInterval(60))
        #expect(notifier.posted.count == 2)
        #expect(notifier.cancelled.isEmpty)
    }

    @Test func resetIsConfirmedByTheNextWindow() {
        let alerts = alerts
        alerts.update(limits(session: 90), isAuthorized: true, now: now)
        // Après l'heure prévue, la nouvelle fenêtre confirme la notification déjà programmée.
        let later = now.addingTimeInterval(3700)
        alerts.update(limits(session: 2, resets: 5 * 3600, at: later), isAuthorized: true, now: later)
        #expect(notifier.posted.count == 2)
        #expect(notifier.cancelled.isEmpty)
        #expect(alerts.alertedWindow(.session) == nil)
        // La nouvelle fenêtre a sa propre alerte.
        alerts.update(limits(session: 85, resets: 4 * 3600, at: later.addingTimeInterval(3600)), isAuthorized: true, now: later.addingTimeInterval(3600))
        #expect(notifier.posted.count == 4)
    }

    @Test func earlyWindowChangeCancelsAndAnnouncesReset() {
        let alerts = alerts
        alerts.update(limits(session: 90), isAuthorized: true, now: now)
        let soon = now.addingTimeInterval(600)
        alerts.update(limits(session: 4, resets: 5 * 3600, at: soon), isAuthorized: true, now: soon)
        #expect(notifier.cancelled == ["limit-reset-session"])
        #expect(notifier.posted.last == .init(id: "limit-reset-session", title: "Limite 5 h de Claude réinitialisée", target: .claude, at: nil))
        #expect(alerts.alertedWindow(.session) == nil)
    }

    @Test func noResetWithoutAThresholdAlert() {
        let alerts = alerts
        alerts.update(limits(session: 30), isAuthorized: true, now: now)
        let later = now.addingTimeInterval(3700)
        alerts.update(limits(session: 1, resets: 5 * 3600, at: later), isAuthorized: true, now: later)
        #expect(notifier.posted.isEmpty)
    }

    @Test func unknownWindowDecidesNothing() {
        let alerts = alerts
        alerts.update(limits(session: 90), isAuthorized: true, now: now)
        let state = alerts.alertedWindow(.session)
        alerts.update(nil, isAuthorized: true, now: now.addingTimeInterval(60))
        alerts.update(limits(session: 10, resets: nil), isAuthorized: true, now: now.addingTimeInterval(120))
        #expect(notifier.posted.count == 2)
        #expect(notifier.cancelled.isEmpty)
        #expect(alerts.alertedWindow(.session) == state)
        // Fenêtre inconnue dès le départ : rien non plus.
        let other = LimitAlerts(notifier: notifier, defaults: MemoryDefaults())
        other.update(limits(session: 99, resets: nil), isAuthorized: true, now: now)
        #expect(notifier.posted.count == 2)
    }

    @Test func respectsAuthorizationSettingsAndThreshold() {
        let alerts = alerts
        alerts.update(limits(session: 99, week: 99), isAuthorized: false, now: now)
        #expect(notifier.posted.isEmpty)
        // 7 jours désactivée par défaut.
        alerts.update(limits(session: 10, week: 99), isAuthorized: true, now: now)
        #expect(notifier.posted.isEmpty)
        defaults.set(true, forKey: LimitAlerts.Kind.week.enabledKey)
        alerts.update(limits(session: 10, week: 99), isAuthorized: true, now: now)
        #expect(notifier.posted.map(\.id) == ["limit-threshold-week", "limit-reset-week"])
        defaults.set(95, forKey: LimitAlerts.thresholdKey)
        alerts.update(limits(session: 90), isAuthorized: true, now: now)
        #expect(notifier.posted.count == 2)
        defaults.set(false, forKey: LimitAlerts.Kind.session.enabledKey)
        alerts.update(limits(session: 99), isAuthorized: true, now: now)
        #expect(notifier.posted.count == 2)
        alerts.disable(.week)
        #expect(notifier.cancelled == ["limit-reset-week"])
        #expect(alerts.alertedWindow(.week) == nil)
    }

    @Test func refreshesMoreOftenNearTheThreshold() {
        #expect(LimitAlerts.refreshInterval(for: nil) == 300)
        #expect(LimitAlerts.refreshInterval(for: limits(session: 70)) == 300)
        #expect(LimitAlerts.refreshInterval(for: limits(session: 71)) == 120)
        #expect(LimitAlerts.refreshInterval(for: limits(session: 10, week: 75)) == 120)
    }

    @Test func permissionIsOnlyRequestedOnDemand() async {
        let access = NotificationAccess(notifier: notifier)
        await access.refresh()
        #expect(access.permission == .notDetermined)
        #expect(notifier.requests == 0)
        notifier.grants = false
        await access.requestIfNeeded()
        #expect(access.permission == .denied)
        // Un refus ne se redemande pas : il se change dans Réglages Système.
        await access.requestIfNeeded()
        #expect(notifier.requests == 1)
    }
}

@MainActor
final class ReminderTests {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let defaults = MemoryDefaults()
    var shown: [String] = []
    var ended: [String] = []

    func reminders() -> MeetingReminders {
        let reminders = MeetingReminders(defaults: defaults) { [unowned self] in now }
        reminders.onShow = { [unowned self] in shown.append($0.event.title) }
        reminders.onEnd = { [unowned self] in ended.append($0.event.title) }
        return reminders
    }

    func event(_ title: String, in minutes: Double, id: String? = nil, allDay: Bool = false, meeting: Bool = false) -> AgendaEvent {
        let start = now.addingTimeInterval(minutes * 60)
        return AgendaEvent(title: title, start: start, end: start.addingTimeInterval(1800), isAllDay: allDay,
                           meeting: meeting ? URL(string: "https://meet.google.com/abc-defg-hij") : nil, id: id ?? title)
    }

    @Test func timerWakesExactlyAtTheLeadTime() {
        let reminders = reminders()
        reminders.update([event("Point", in: 30), event("Plus tard", in: 90)])
        #expect(reminders.wakeAt == now.addingTimeInterval(25 * 60))
        defaults.set(10, forKey: ReminderPlan.leadKey)
        reminders.reschedule()
        #expect(reminders.wakeAt == now.addingTimeInterval(20 * 60))
        // Délai hors liste : 5 min par défaut.
        defaults.set(7, forKey: ReminderPlan.leadKey)
        #expect(reminders.lead == 5)
        reminders.stop()
    }

    @Test func showsOncePerEventThenEndsFiveMinutesAfterStart() {
        let reminders = reminders()
        let events = [event("Point", in: 30)]
        reminders.update(events)
        now = now.addingTimeInterval(25 * 60)
        reminders.reschedule()
        #expect(shown == ["Point"])
        #expect(reminders.wakeAt == events[0].start.addingTimeInterval(300))
        // Nouvelle lecture de l'agenda, ou relance de l'app : pas de second rappel.
        reminders.update(events)
        let again = self.reminders()
        again.update(events)
        #expect(shown == ["Point"])
        now = events[0].start.addingTimeInterval(300)
        reminders.reschedule()
        #expect(ended == ["Point"])
        #expect(reminders.wakeAt == nil)
        reminders.stop()
        again.stop()
    }

    @Test func movedEventIsRemindedAgain() {
        let reminders = reminders()
        reminders.update([event("Point", in: 4)])
        #expect(shown == ["Point"])
        // Déplacé d'une heure : même identifiant, autre heure de début.
        reminders.update([event("Point", in: 64)])
        #expect(ended == ["Point"])
        now = now.addingTimeInterval(60 * 60)
        reminders.reschedule()
        #expect(shown == ["Point", "Point"])
        reminders.stop()
    }

    @Test func skipsAllDayEventsWithoutIDAndOptionallyWithoutVideo() {
        let reminders = reminders()
        var anonymous = event("Sans identifiant", in: 2)
        anonymous.id = nil
        reminders.update([event("Férié", in: 2, allDay: true), anonymous, event("Sans visio", in: 3)])
        #expect(shown == ["Sans visio"])
        reminders.dismiss("Sans visio|\(Int(now.addingTimeInterval(180).timeIntervalSince1970))")
        defaults.set(true, forKey: ReminderPlan.videoOnlyKey)
        reminders.update([event("Autre sans visio", in: 4), event("Visio", in: 20, meeting: true)])
        #expect(shown == ["Sans visio"])
        #expect(reminders.wakeAt == now.addingTimeInterval(15 * 60))
        defaults.set(false, forKey: ReminderPlan.enabledKey)
        reminders.reschedule()
        #expect(reminders.wakeAt == nil)
        reminders.stop()
    }

    @Test func calendarDropsDeclinedCancelledAndAllDayEvents() throws {
        let json = #"""
        {"items":[
          {"id":"a","status":"confirmed","summary":"Accepté","start":{"dateTime":"2027-01-15T10:00:00+01:00"},"end":{"dateTime":"2027-01-15T10:30:00+01:00"}},
          {"id":"b","status":"cancelled","summary":"Annulé","start":{"dateTime":"2027-01-15T11:00:00+01:00"},"end":{"dateTime":"2027-01-15T11:30:00+01:00"}},
          {"id":"c","summary":"Décliné","attendees":[{"self":true,"responseStatus":"declined"}],"start":{"dateTime":"2027-01-15T12:00:00+01:00"},"end":{"dateTime":"2027-01-15T12:30:00+01:00"}},
          {"id":"d","summary":"Journée","start":{"date":"2027-01-15"},"end":{"date":"2027-01-16"}}
        ]}
        """#
        let list = try JSONDecoder().decode(CalendarEventList.self, from: Data(json.utf8))
        let calendar = Calendar(identifier: .gregorian)
        let summary = AgendaSummary(events: list.events(calendar: calendar), now: try #require(UsageLineParser.date("2027-01-15T08:00:00Z")))
        #expect(summary.timed.map(\.title) == ["Accepté"])
        #expect(summary.timed.first?.id == "a")
    }

    @Test func wakeFromSleepShowsALateReminderButNotAFinishedOne() {
        let reminders = reminders()
        reminders.observeSystem()
        reminders.update([event("Pendant la veille", in: 30), event("Bien plus tard", in: 120)])
        // Le Mac dort pendant l'instant du rappel ; il se réveille 2 min après le début.
        now = now.addingTimeInterval(32 * 60)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(shown == ["Pendant la veille"])
        // Réveil après la fin du rappel : rien n'est montré, la minuterie vise le suivant.
        now = now.addingTimeInterval(60 * 60)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(shown == ["Pendant la veille"])
        #expect(reminders.wakeAt == now.addingTimeInterval(-92 * 60 + 115 * 60))
        reminders.stop()
    }

    @Test func clockAndTimeZoneChangesRecomputeTheTimer() {
        let reminders = reminders()
        reminders.observeSystem()
        let meeting = event("Point", in: 60)
        reminders.update([meeting])
        let fire = reminders.wakeAt
        // Changement de fuseau : l'instant absolu du rappel ne change pas.
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        #expect(reminders.wakeAt == fire)
        #expect(shown.isEmpty)
        // L'horloge avance d'un coup au-delà du rappel.
        now = now.addingTimeInterval(57 * 60)
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        #expect(shown == ["Point"])
        reminders.stop()
        // Arrêtée, la minuterie n'écoute plus le système.
        now = now.addingTimeInterval(3600)
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        #expect(ended.isEmpty)
    }

    @Test func nextMeetingReplacesThePreviousReminder() {
        let reminders = reminders()
        reminders.update([event("Premier", in: 3), event("Second", in: 8)])
        #expect(shown == ["Premier"])
        now = now.addingTimeInterval(3 * 60)
        reminders.reschedule()
        #expect(ended == ["Premier"])
        #expect(shown == ["Premier", "Second"])
        reminders.stop()
    }

    @Test func realTimerFiresWithoutPolling() async throws {
        let reminders = MeetingReminders(defaults: defaults)
        var fired: Date?
        reminders.onShow = { _ in fired = .now }
        defaults.set(1, forKey: ReminderPlan.leadKey)
        let start = Date.now.addingTimeInterval(60.4)
        reminders.update([AgendaEvent(title: "Bientôt", start: start, end: start.addingTimeInterval(600), isAllDay: false, id: "x")])
        #expect(fired == nil)
        try await Task.sleep(for: .seconds(1.2))
        let at = try #require(fired)
        #expect(abs(at.timeIntervalSince(start.addingTimeInterval(-60))) < 0.5)
        reminders.stop()
    }
}

@MainActor
struct ReminderTabTests {
    @Test func reminderOpensCalendarPinnedWithoutPointerAndCollapsesOnEnd() {
        let model = TabModel(delays: .init(collapse: .zero, collapseAfterPeriodChange: .zero, open: .zero, openAfterExpanding: .zero))
        let start = Date.now.addingTimeInterval(300)
        let reminder = MeetingReminder(event: AgendaEvent(title: "Point", start: start, end: start.addingTimeInterval(1800), isAllDay: false, id: "a"),
                                       key: "a|1", ends: start.addingTimeInterval(300))
        model.show(reminder)
        #expect(model.isExpanded)
        #expect(model.openItem == .agenda)
        #expect(model.isPinned)
        #expect(model.reminder == reminder)
        // Pointeur loin de la forme : les clics passent à travers et la languette reste ouverte.
        let size = CGSize(width: 354, height: 900)
        #expect(!model.pointerMoved(to: CGPoint(x: 5, y: 5), in: size))
        #expect(model.isExpanded)
        model.endReminder("autre")
        #expect(model.isExpanded)
        model.endReminder("a|1")
        #expect(!model.isExpanded)
        #expect(model.reminder == nil)
        #expect(!model.isPinned)
    }

    @Test func countdownWording() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ReminderCard.countdown(to: now.addingTimeInterval(299), now: now) == "Dans 5 min")
        #expect(ReminderCard.countdown(to: now, now: now) == "Commence maintenant")
        #expect(ReminderCard.countdown(to: now.addingTimeInterval(-130), now: now) == "Commencé depuis 2 min")
    }
}
