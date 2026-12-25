import Foundation
import Testing
@testable import ToolbarKit

/// Dossier de logs temporaire, rempli uniquement de lignes synthétiques.
private final class LogFolder {
    let root = URL.temporaryDirectory.appending(path: "toolbar-tests-\(UUID().uuidString)")
    var cache: URL { root.appending(path: "cache.json") }
    var logs: URL { root.appending(path: "projects") }

    init() throws { try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ text: String, to name: String = "session.jsonl") throws {
        let url = logs.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func append(_ text: String, to name: String = "session.jsonl") throws {
        let handle = try FileHandle(forWritingTo: logs.appending(path: name))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func store() -> TokenUsageStore { TokenUsageStore(roots: [logs], cacheURL: cache) }
}

private func line(id: String? = "msg_1", request: String? = "req_1", model: String = "claude-opus-5-5",
                  type: String = "assistant", time: String = "2026-01-15T12:00:00.000Z",
                  input: Int = 10, output: Int = 5, created: Int = 0, read: Int = 0, text: String = "x") -> String {
    let idField = id.map { #""id":"\#($0)","# } ?? ""
    let requestField = request.map { #""requestId":"\#($0)","# } ?? ""
    return #"{"type":"\#(type)",\#(requestField)"timestamp":"\#(time)","message":{\#(idField)"model":"\#(model)","#
        + #""content":[{"type":"text","text":"\#(text)"}],"usage":{"input_tokens":\#(input),"output_tokens":\#(output),"#
        + #""cache_creation_input_tokens":\#(created),"cache_read_input_tokens":\#(read)}}}"# + "\n"
}

struct TokenUsageTests {
    private let folder: LogFolder

    init() throws { folder = try LogFolder() }

    private func total(_ store: TokenUsageStore? = nil) async -> TokenCounts {
        await (store ?? folder.store()).refresh()[.all].total
    }

    @Test func deduplicatesAcrossLinesAndFilesKeepingMaximumOfEachField() async throws {
        try folder.write(line(input: 10, output: 1, read: 900) + line(input: 3, output: 40, created: 7))
        try folder.write(line(input: 10, output: 12), to: "projet/subagents/agent.jsonl")
        #expect(await total() == TokenCounts(input: 10, output: 40, cacheCreation: 7, cacheRead: 900))
    }

    @Test func distinguishesRequestsOfSameMessage() async throws {
        try folder.write(line(request: "a") + line(request: "b"))
        #expect(await total().input == 20)
    }

    @Test func missingRequestIDJoinsTheOnlyMatchingResponse() async throws {
        try folder.write(line(request: nil, output: 9) + line(output: 5) + line(id: "msg_2", request: nil, output: 1))
        #expect(await total() == TokenCounts(input: 20, output: 10))
    }

    @Test func missingMessageIDIsNeverMerged() async throws {
        try folder.write(line(id: nil, request: nil) + line(id: nil, request: nil))
        #expect(await total().input == 20)
    }

    @Test func ignoresSyntheticOtherTypesNestedMessagesAndInvalidJSON() async throws {
        let nested = #"{"type":"progress","data":"# + line(id: "n").dropLast() + "}\n"
        try folder.write(line(id: "s", model: "<synthetic>") + line(id: "u", type: "user") + nested
            + #"{"type":"assistant","message":{"usage":"# + "\n\n" + line(id: "ok"))
        let report = await folder.store().refresh()[.all]
        #expect(report.models == [ModelUsage(name: "Opus 5.5", counts: TokenCounts(input: 10, output: 5))])
    }

    @Test func waitsForTruncatedLastLineThenReadsItOnce() async throws {
        let second = line(id: "msg_2", output: 100)
        try folder.write(line() + second.prefix(80))
        let store = folder.store()
        #expect(await total(store).output == 5)
        try folder.append(String(second.dropFirst(80)))
        #expect(await total(store).output == 105)
        #expect(await total(store).output == 105)
    }

    @Test func incrementalAppendUpdatesExistingResponse() async throws {
        try folder.write(line(output: 5))
        let store = folder.store()
        _ = await total(store)
        try folder.append(line(output: 50) + line(id: "msg_2", output: 1))
        #expect(await total(store) == TokenCounts(input: 20, output: 51))
    }

    @Test func rereadsShrunkenFileAndForgetsDeletedFile() async throws {
        try folder.write(line() + line(id: "msg_2"))
        try folder.write(line(id: "other", request: nil, input: 1), to: "b.jsonl")
        let store = folder.store()
        #expect(await total(store).input == 21)
        let handle = try FileHandle(forWritingTo: folder.logs.appending(path: "session.jsonl"))
        try handle.truncate(atOffset: UInt64(line().utf8.count))
        try handle.close()
        #expect(await total(store).input == 11)
        try FileManager.default.removeItem(at: folder.logs.appending(path: "b.jsonl"))
        #expect(await total(store).input == 10)
    }

    @Test func diskCacheResumesWithoutStoringContent() async throws {
        try folder.write(line(text: "CONTENU-PRIVE"), to: "nom-de-projet/session.jsonl")
        _ = await total()
        let cache = try String(contentsOf: folder.cache, encoding: .utf8)
        for secret in ["CONTENU-PRIVE", "nom-de-projet", "msg_1", "req_1"] { #expect(!cache.contains(secret)) }
        try folder.append(line(id: "msg_2"), to: "nom-de-projet/session.jsonl")
        #expect(await total().input == 20)
    }

    @Test func readsLinesLargerThanTheBuffer() async throws {
        let big = String(repeating: "a", count: 3 << 20)
        try folder.write(line() + line(id: "msg_2", text: big) + line(id: "msg_3"))
        #expect(await total().input == 30)
    }

    @Test func missingFolderGivesEmptySnapshot() async {
        let store = TokenUsageStore(roots: [folder.root.appending(path: "absent")], cacheURL: nil)
        let snapshot = await store.refresh()
        #expect(snapshot.fileCount == 0)
        #expect(snapshot[.all].models.isEmpty)
    }

    @Test func periodsFollowLocalDays() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        // Le 15 janvier à Paris commence le 14 à 23:00 UTC.
        try folder.write(line(id: "a", time: "2026-01-14T22:59:59.999Z", input: 1)
            + line(id: "b", time: "2026-01-14T23:00:00.000Z", input: 10)
            + line(id: "c", time: "2026-01-08T23:00:00Z", input: 100)
            + line(id: "d", time: "2026-01-08T22:59:59.000Z", input: 1_000)
            + line(id: "e", time: "2025-12-16T22:59:59.000Z", input: 10_000)
            + line(id: "f", time: "illisible", input: 100_000))
        let now = try #require(UsageLineParser.date("2026-01-15T09:00:00Z"))
        let snapshot = await folder.store().refresh(now: now, calendar: calendar)
        #expect(snapshot[.today].total.input == 10)
        #expect(snapshot[.week].total.input == 111)
        #expect(snapshot[.month].total.input == 1_111)
        #expect(snapshot[.all].total.input == 111_111)
    }
}
