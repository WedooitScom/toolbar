import Foundation
import Testing
@testable import ToolbarKit

/// Lignes inventées au format des journaux de Codex CLI : aucune vraie session n'est lue.
private enum Fixture {
    static func window(_ used: Double, _ minutes: Int, _ resets: Int) -> String {
        #"{"used_percent":\#(used),"window_minutes":\#(minutes),"resets_at":\#(resets)}"#
    }

    static func tokens(time: String = "2026-01-15T12:00:00.000Z", input: Int = 100, cached: Int = 40, output: Int = 20,
                       info: Bool = true, primary: String? = window(12, 300, 1_768_500_000),
                       secondary: String? = window(30, 10080, 1_769_000_000), rateLimits: Bool = true,
                       limitID: String = "codex", plan: String = "plus") -> String {
        let usage = #"{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":\#(output),"reasoning_output_tokens":5,"cache_write_input_tokens":0,"total_tokens":\#(input + output)}"#
        let infoField = info ? #"{"total_token_usage":\#(usage),"last_token_usage":\#(usage),"model_context_window":200000}"# : "null"
        let limits = rateLimits
            ? #"{"limit_id":"\#(limitID)","primary":\#(primary ?? "null"),"secondary":\#(secondary ?? "null"),"credits":{"has_credits":false,"unlimited":false,"balance":"0"},"plan_type":"\#(plan)","rate_limit_reached_type":null}"#
            : "null"
        return #"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"token_count","info":\#(infoField),"rate_limits":\#(limits)}}"# + "\n"
    }

    static func context(_ model: String, time: String = "2026-01-15T11:59:00.000Z") -> String {
        #"{"timestamp":"\#(time)","type":"turn_context","payload":{"turn_id":"t","cwd":"/tmp/exemple","model":"\#(model)","effort":"high"}}"# + "\n"
    }

    /// Message qui cite les mots recherchés : il ne doit jamais être pris pour un compteur.
    static let message = #"{"timestamp":"2026-01-15T12:00:30.000Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"\"type\":\"token_count\" \"type\":\"turn_context\" \"model\":\"piège\""}]}}"# + "\n"
}

private func parse(_ text: String) -> CodexLineParser.Event? {
    var bytes = Array(text.trimmingCharacters(in: .newlines).utf8)
    return bytes.withUnsafeMutableBytes { CodexLineParser.parse(UnsafeRawBufferPointer($0)) }
}

private func limits(_ event: CodexLineParser.Event?) -> CodexLimits? {
    if case .tokens(_, _, let limits)? = event { return limits }
    return nil
}

private func total(_ event: CodexLineParser.Event?) -> CodexTotals? {
    if case .tokens(_, let total, _)? = event { return total }
    return nil
}

struct CodexParserTests {
    @Test func readsBothWindowsShortestFirst() throws {
        let event = parse(Fixture.tokens(primary: Fixture.window(30, 10080, 1_769_000_000), secondary: Fixture.window(12, 300, 1_768_500_000)))
        let limits = try #require(limits(event))
        #expect(limits.windows.map(\.minutes) == [300, 10080])
        #expect(limits.windows.map(\.used) == [12, 30])
        #expect(limits.windows[0].resetsAt == Date(timeIntervalSince1970: 1_768_500_000))
        #expect(limits.plan == "plus")
        #expect(limits.readAt == UsageLineParser.date("2026-01-15T12:00:00.000Z"))
        #expect(total(event) == CodexTotals(input: 100, cached: 40, output: 20, cacheWrite: 0))
    }

    @Test func nullWindowsAreSkipped() throws {
        let weekOnly = try #require(limits(parse(Fixture.tokens(primary: Fixture.window(2, 10080, 1_769_000_000), secondary: nil, plan: "prolite"))))
        #expect(weekOnly.windows.map(\.minutes) == [10080])
        #expect(weekOnly.planName == "Pro Lite")
        let sessionOnly = try #require(limits(parse(Fixture.tokens(primary: nil))))
        #expect(sessionOnly.windows.map(\.minutes) == [10080])
        // Aucune fenêtre : pas de limites, mais les compteurs restent.
        let none = parse(Fixture.tokens(primary: nil, secondary: nil))
        #expect(limits(none) == nil)
        #expect(total(none) != nil)
    }

    @Test func nullInfoOrRateLimits() {
        let noInfo = parse(Fixture.tokens(info: false))
        #expect(total(noInfo) == nil)
        #expect(limits(noInfo) != nil)
        let noLimits = parse(Fixture.tokens(rateLimits: false))
        #expect(limits(noLimits) == nil)
        #expect(total(noLimits) != nil)
        // Autre compteur que celui de Codex : ignoré.
        #expect(limits(parse(Fixture.tokens(limitID: "autre"))) == nil)
    }

    @Test func modelAndUnrelatedLines() {
        #expect(parse(Fixture.context("gpt-6.3-exemple")) == .model("gpt-6.3-exemple"))
        #expect(parse(Fixture.message) == nil)
        #expect(parse(#"{"timestamp":"2026-01-15T12:00:00.000Z","type":"session_meta","payload":{"id":"x"}}"#) == nil)
        #expect(parse("pas du JSON \"type\":\"token_count\"") == nil)
        // Ligne trop longue : un message, jamais décodé.
        let long = Fixture.context("gpt-long").replacingOccurrences(of: "high", with: String(repeating: "a", count: CodexLineParser.maximumLength))
        #expect(parse(long) == nil)
    }

    @Test func deltasSplitCacheAndSurviveResets() {
        let first = CodexTotals(input: 100, cached: 40, output: 20)
        #expect(first.delta(since: nil) == TokenCounts(input: 60, output: 20, cacheCreation: 0, cacheRead: 40))
        let second = CodexTotals(input: 150, cached: 70, output: 35)
        #expect(second.delta(since: first) == TokenCounts(input: 20, output: 15, cacheCreation: 0, cacheRead: 30))
        #expect(second.delta(since: second) == TokenCounts())
        // Compteur qui recule : nouvelle base.
        let restarted = CodexTotals(input: 10, cached: 0, output: 1)
        #expect(restarted.delta(since: second) == TokenCounts(input: 10, output: 1))
    }

    @Test func passedResetIsNotCurrent() throws {
        let readAt = Date(timeIntervalSince1970: 1_768_000_000)
        let limits = CodexLimits(windows: [.init(used: 80, minutes: 300, resetsAt: readAt.addingTimeInterval(3600)),
                                           .init(used: 40, minutes: 10080, resetsAt: readAt.addingTimeInterval(86_400))],
                                 plan: "pro", readAt: readAt)
        #expect(limits.gauge(at: readAt.addingTimeInterval(60))?.used == 80)
        let later = readAt.addingTimeInterval(7200)
        #expect(!limits.windows[0].isCurrent(at: later, readAt: readAt))
        #expect(limits.windows[1].isCurrent(at: later, readAt: readAt))
        #expect(limits.gauge(at: later) == nil)
        // Sans heure de réinitialisation : quelques minutes seulement.
        let unknown = CodexLimits.Window(used: 5, minutes: 300, resetsAt: nil)
        #expect(unknown.isCurrent(at: readAt.addingTimeInterval(60), readAt: readAt))
        #expect(!unknown.isCurrent(at: readAt.addingTimeInterval(3600), readAt: readAt))
    }

    @Test(arguments: [(300, "5 heures"), (10080, "7 jours"), (1440, "1 jour"), (60, "1 heure"), (90, "90 min")])
    func windowNames(minutes: Int, name: String) {
        #expect(CodexLimits.Window.name(minutes: minutes) == name)
    }
}

/// Dossier `.codex` temporaire, rempli de lignes inventées. Le vrai `~/.codex` n'est jamais lu.
private final class CodexFolder {
    let root = URL.temporaryDirectory.appending(path: "toolbar-codex-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ text: String, to name: String, modified: Date? = nil) throws {
        let url = root.appending(path: "sessions/2026/01/15").appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path(percentEncoded: false)) }
    }

    func append(_ text: String, to name: String) throws {
        let handle = try FileHandle(forWritingTo: root.appending(path: "sessions/2026/01/15").appending(path: name))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }
}

struct CodexStoreTests {
    private let now = UsageLineParser.date("2026-01-15T18:00:00.000Z")!
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    @Test func missingFolderIsEmpty() async {
        let store = CodexUsageStore(root: URL.temporaryDirectory.appending(path: "toolbar-absent-\(UUID().uuidString)"))
        let snapshot = await store.refresh(now: now, calendar: calendar)
        #expect(!snapshot.hasFolder)
        #expect(snapshot.limits == nil)
        #expect(snapshot.usage.fileCount == 0)
        #expect(snapshot.lastActivity == nil)
    }

    @Test func attributesTokensToModelsAndKeepsLatestLimits() async throws {
        let folder = CodexFolder()
        // Deux sessions : la plus récente porte les dernières limites, quel que soit l'ordre des fichiers.
        try folder.write(Fixture.context("gpt-exemple-a") + Fixture.message
                         + Fixture.tokens(time: "2026-01-15T12:00:00.000Z", input: 100, cached: 40, output: 20)
                         + Fixture.tokens(time: "2026-01-15T12:01:00.000Z", input: 100, cached: 40, output: 20)
                         + Fixture.context("gpt-exemple-b")
                         + Fixture.tokens(time: "2026-01-15T12:05:00.000Z", input: 300, cached: 140, output: 50,
                                          primary: Fixture.window(60, 300, 1_768_500_000)),
                         to: "rollout-b.jsonl")
        try folder.write(Fixture.context("gpt-exemple-a")
                         + Fixture.tokens(time: "2026-01-10T09:00:00.000Z", input: 1000, cached: 0, output: 100,
                                          primary: Fixture.window(99, 300, 1_768_000_000)),
                         to: "rollout-a.jsonl")
        let store = CodexUsageStore(root: folder.root)
        let snapshot = await store.refresh(now: now, calendar: calendar)
        #expect(snapshot.hasFolder)
        #expect(snapshot.usage.fileCount == 2)
        #expect(snapshot.limits?.windows.first?.used == 60)
        #expect(snapshot.lastActivity == UsageLineParser.date("2026-01-15T12:05:00.000Z"))

        let today = snapshot.usage[.today]
        #expect(today.models.map(\.name) == ["gpt-exemple-b", "gpt-exemple-a"])
        // a : 60 entrée hors cache + 20 sortie ; le doublon ne compte pas. b : la différence.
        #expect(today.models.first { $0.name == "gpt-exemple-a" }?.counts == TokenCounts(input: 60, output: 20, cacheCreation: 0, cacheRead: 40))
        #expect(today.models.first { $0.name == "gpt-exemple-b" }?.counts == TokenCounts(input: 100, output: 30, cacheCreation: 0, cacheRead: 100))
        let week = snapshot.usage[.week]
        #expect(week.models.first { $0.name == "gpt-exemple-a" }?.counts.main == 60 + 20 + 1000 + 100)
    }

    @Test func rereadsOnlyAppendedLines() async throws {
        let folder = CodexFolder()
        try folder.write(Fixture.context("gpt-exemple") + Fixture.tokens(input: 100, cached: 0, output: 10), to: "rollout.jsonl")
        let store = CodexUsageStore(root: folder.root)
        #expect(await store.refresh(now: now, calendar: calendar).usage[.today].total.main == 110)
        // La reprise garde le modèle et le dernier total : seule la différence s'ajoute.
        try folder.append(Fixture.tokens(time: "2026-01-15T13:00:00.000Z", input: 150, cached: 0, output: 20,
                                         primary: Fixture.window(70, 300, 1_768_600_000)), to: "rollout.jsonl")
        let snapshot = await store.refresh(now: now, calendar: calendar)
        #expect(snapshot.usage[.today].models.map(\.name) == ["gpt-exemple"])
        #expect(snapshot.usage[.today].total.main == 170)
        #expect(snapshot.limits?.windows.first?.used == 70)
    }
}

@MainActor
struct CodexAlertsTests {
    let notifier = FakeNotifier()
    let defaults = MemoryDefaults()
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func limits(session: Double, week: Double = 10, at: Date? = nil) -> CodexLimits {
        let readAt = at ?? now
        return CodexLimits(windows: [.init(used: session, minutes: 300, resetsAt: readAt.addingTimeInterval(3600)),
                                     .init(used: week, minutes: 10080, resetsAt: readAt.addingTimeInterval(86_400))],
                           plan: "plus", readAt: readAt)
    }

    @Test func alertsOnceAndOpensChatGPT() {
        let alerts = LimitAlerts(notifier: notifier, defaults: defaults)
        alerts.update(codex: limits(session: 79), isAuthorized: true, now: now)
        #expect(notifier.posted.isEmpty)
        alerts.update(codex: limits(session: 85), isAuthorized: true, now: now)
        #expect(notifier.posted.map(\.id) == ["limit-threshold-codexSession", "limit-reset-codexSession"])
        #expect(notifier.posted[0].title == "Limite 5 heures de Codex : 85 % utilisés")
        #expect(notifier.posted[1].at == now.addingTimeInterval(3600))
        #expect(notifier.posted.allSatisfy { $0.target == .codex })
        // Mêmes limites relues à la minute suivante : rien de plus.
        alerts.update(codex: limits(session: 85), isAuthorized: true, now: now.addingTimeInterval(60))
        #expect(notifier.posted.count == 2)
        #expect(NotificationTarget.codex.item == .codex)
    }

    @Test func weekIsOffByDefaultAndClaudeIsSeparate() {
        let alerts = LimitAlerts(notifier: notifier, defaults: defaults)
        alerts.update(codex: limits(session: 10, week: 99), isAuthorized: true, now: now)
        #expect(notifier.posted.isEmpty)
        defaults.set(true, forKey: LimitAlerts.Kind.codexWeek.enabledKey)
        alerts.update(codex: limits(session: 10, week: 99), isAuthorized: true, now: now)
        #expect(notifier.posted.map(\.id) == ["limit-threshold-codexWeek", "limit-reset-codexWeek"])
        // Une alerte Codex ne compte pas pour Claude.
        #expect(alerts.alertedWindow(.week) == nil)
        alerts.update(codex: nil, isAuthorized: true, now: now)
        #expect(notifier.posted.count == 2)
    }

    @Test func passedWindowRaisesNothing() {
        let alerts = LimitAlerts(notifier: notifier, defaults: defaults)
        alerts.update(codex: limits(session: 95, at: now.addingTimeInterval(-7200)), isAuthorized: true, now: now)
        #expect(notifier.posted.isEmpty)
    }
}
