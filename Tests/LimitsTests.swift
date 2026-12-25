import Foundation
import Testing
@testable import ToolbarKit

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

struct SubscriptionLimitsTests {
    private let now = date("2026-12-19T19:00:00Z")
    private let paris = TimeZone(identifier: "Europe/Paris")!

    private func parse(_ text: String) -> SubscriptionLimits? {
        SubscriptionLimits(usageText: text, now: now, timeZone: paris)
    }

    @Test func readsEveryWindow() throws {
        let limits = try #require(parse("""
            You are currently using your subscription to power your Claude Code usage

            Current session: 49% used · resets Dec 19 at 11:40pm (Europe/Brussels)
            Current week (all models): 27% used · resets Dec 21 at 9pm (Europe/Brussels)
            Current week (Fable): 12.5% used · resets Dec 21 at 9pm (Europe/Brussels)

              78%  Start fresh when you switch tasks
            """))
        #expect(limits.session == .init(used: 49, resetsAt: date("2026-12-19T22:40:00Z")))
        #expect(limits.week == .init(used: 27, resetsAt: date("2026-12-21T20:00:00Z")))
        #expect(limits.models == [.init(name: "Fable", window: .init(used: 12.5, resetsAt: date("2026-12-21T20:00:00Z")))])
    }

    @Test func missingLinesStayMissing() throws {
        let limits = try #require(parse("Current week (all models): 3% used"))
        #expect(limits.session == nil)
        #expect(limits.week == .init(used: 3, resetsAt: nil))
    }

    @Test(arguments: [
        "", "Utilisation : 49 %", "Current session: 49% left", "Current session: 149% used", "Current session: ?% used",
        "Current session (beta): 4% used", "Current month: 4% used",
    ]) func unknownFormatGivesNothing(text: String) {
        #expect(parse(text) == nil)
    }

    @Test(arguments: [
        ("Dec 21 at 9pm (America/New_York)", "2026-12-22T02:00:00Z"),
        ("Dec 21 at 9:05am", "2026-12-21T08:05:00Z"),
        ("Dec 20 at 12am (UTC)", "2026-12-20T00:00:00Z"),
        ("Dec 20 at 12:30pm (UTC)", "2026-12-20T12:30:00Z"),
        ("Jan 2 at 9am (UTC)", "2027-01-02T09:00:00Z"),
        ("Jan 2, 2027 at 9am (UTC)", "2027-01-02T09:00:00Z"),
        ("7pm", "2026-12-20T18:00:00Z"),
        ("11:40pm", "2026-12-19T22:40:00Z"),
    ]) func resetDates(text: String, expected: String) {
        #expect(SubscriptionLimits.resetDate(text, now: now, timeZone: paris) == date(expected))
    }

    @Test(arguments: ["bientôt", "Dec 32 at 9am", "Foo 3 at 9am", "Dec 21 at 25pm", "Dec 21 at 9:75pm", "9pm (Mars/Olympus)"])
    func unreadableResetIsUnknown(text: String) {
        #expect(SubscriptionLimits.resetDate(text, now: now, timeZone: paris) == nil)
    }

    @Test func percentagesDisappearAfterReset() throws {
        let limits = try #require(parse("""
            Current session: 49% used · resets Dec 19 at 11:40pm (Europe/Brussels)
            Current week (all models): 27% used · resets Dec 21 at 9pm (Europe/Brussels)
            Current week (Fable): 5% used
            """))
        #expect(limits.current(at: now) == limits)
        let later = limits.current(at: date("2026-12-19T22:40:00Z"))
        #expect(later.session == nil)
        #expect(later.week?.used == 27)
        #expect(later.models.isEmpty)
        #expect(limits.current(at: date("2026-12-22T00:00:00Z")).isEmpty)
    }

    @Test(arguments: [(13_620, "dans 3 h 47"), (176_400, "dans 2 j 1 h"), (720, "dans 12 min"), (3_600, "dans 1 h 00"), (5, "dans 1 min")])
    func delays(seconds: Int, expected: String) {
        #expect(Format.delay(until: now.addingTimeInterval(Double(seconds)), from: now) == expected)
    }
}

/// Faux exécutables : la vraie commande n'est jamais lancée par les tests.
struct ClaudeUsageCommandTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func command(_ script: String, timeout: TimeInterval = 10) throws -> ClaudeUsageCommand {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "claude")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return ClaudeUsageCommand(candidates: ["/inexistant/claude", file.path], timeout: timeout, folder: folder.appending(path: "vide"))
    }

    @Test func passesExactArgumentsFromAnEmptyFolder() async throws {
        let command = try command(#"""
            [ "$#" = 7 ] && [ "$1 $2 $3 $4 $5 $6" = "-p /usage --output-format json --no-session-persistence --setting-sources" ] \
              && [ -z "$7" ] && [ -z "$(ls -A .)" ] && [ "$(basename "$PWD")" = vide ] || exit 9
            echo '{"is_error":false,"result":"Current session: 8% used"}'
            """#)
        #expect(try await command.limits().session?.used == 8)
    }

    @Test func failuresAreExplained() async throws {
        await #expect(throws: LimitsError.exit(3)) { try await command("exit 3").limits() }
        await #expect(throws: LimitsError.unreadable) { try await command("echo bonjour").limits() }
        await #expect(throws: LimitsError.unreadable) {
            try await command(#"echo '{"is_error":true,"result":"Current session: 8% used"}'"#).limits()
        }
        await #expect(throws: LimitsError.timedOut) { try await command("exec sleep 20", timeout: 0.3).limits() }
        await #expect(throws: LimitsError.notFound) { try await ClaudeUsageCommand(candidates: ["/inexistant"]).limits() }
    }

    @Test func customPathReplacesTheUsualOnes() {
        #expect(ClaudeUsageCommand.configured(path: " ~/bin/claude ").candidates == [NSHomeDirectory() + "/bin/claude"])
        #expect(ClaudeUsageCommand.configured(path: "").candidates == ClaudeUsageCommand.usualPaths)
    }
}
