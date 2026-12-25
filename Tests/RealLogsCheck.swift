import Foundation
import Testing
@testable import ToolbarKit

private let logRoot = ProcessInfo.processInfo.environment["TOKEN_LOG_ROOT"]

/// Vérification manuelle sur une copie de vrais logs. N'affiche que des compteurs et des durées.
@Test(.enabled(if: logRoot != nil))
func countsOnRealLogs() async throws {
    let cache = URL.temporaryDirectory.appending(path: "toolbar-check-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: cache) }
    let clock = ContinuousClock()
    let store = TokenUsageStore(roots: [URL(filePath: logRoot!)], cacheURL: cache)

    var snapshot = UsageSnapshot()
    let first = await clock.measure { snapshot = await store.refresh() }
    let second = await clock.measure { #expect(await store.refresh() == snapshot) }
    let relaunch = await clock.measure {
        #expect(await TokenUsageStore(roots: [URL(filePath: logRoot!)], cacheURL: cache).refresh() == snapshot)
    }
    print("CHECK files=\(snapshot.fileCount) first=\(first) second=\(second) relaunch=\(relaunch)")
    for period in UsagePeriod.allCases {
        for model in snapshot[period].models.sorted(by: { $0.name < $1.name }) {
            let c = model.counts
            print("CHECK \(period.rawValue)|\(model.name)|\(c.input)|\(c.output)|\(c.cacheCreation)|\(c.cacheRead)")
        }
    }
}
