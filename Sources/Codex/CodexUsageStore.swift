import Foundation

/// Lit les journaux de Codex CLI (`~/.codex/sessions`), hors du main actor. Seuls les fichiers modifiés
/// depuis la dernière lecture sont relus, à partir de leur dernière ligne lue. Rien n'est écrit dans `~/.codex`.
actor CodexUsageStore {
    private static let maxConcurrentFiles = 4

    private let root: URL
    private var files: [String: CodexFileState] = [:]

    init(root: URL = CodexUsageStore.defaultRoot) {
        self.root = root
    }

    static var defaultRoot: URL { URL.homeDirectory.appending(path: ".codex") }

    func refresh(now: Date = .now, calendar: Calendar = .current) async -> CodexSnapshot {
        let sessions = root.appending(path: "sessions")
        var isFolder: ObjCBool = false
        let hasFolder = FileManager.default.fileExists(atPath: sessions.path(percentEncoded: false), isDirectory: &isFolder) && isFolder.boolValue
        let paths = logPaths([sessions, root.appending(path: "archived_sessions")])
        let previous = files
        var current: [String: CodexFileState] = [:]

        await withTaskGroup(of: (String, CodexFileState?).self) { group in
            var remaining = paths.makeIterator()
            func addNext() {
                guard let path = remaining.next() else { return }
                let state = previous[path]
                group.addTask(priority: .utility) {
                    // Fichier illisible à cet instant : on garde les derniers compteurs connus.
                    (path, (try? CodexLogScanner.scan(path: path, previous: state)) ?? state)
                }
            }
            for _ in 0..<Self.maxConcurrentFiles { addNext() }
            for await (path, state) in group {
                current[path] = state
                addNext()
            }
        }
        files = current

        let states = current.values
        return CodexSnapshot(
            hasFolder: hasFolder,
            limits: states.compactMap(\.limits).max { $0.readAt < $1.readAt },
            usage: .make(records: states.flatMap(\.records), fileCount: paths.count, now: now, calendar: calendar),
            lastActivity: states.compactMap(\.lastActivity).max().map(Date.init(timeIntervalSince1970:)))
    }

    private func logPaths(_ folders: [URL]) -> [String] {
        var paths = Set<String>()
        for folder in folders {
            guard let enumerator = FileManager.default.enumerator(at: folder.resolvingSymlinksInPath(),
                                                                  includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                paths.insert(url.path(percentEncoded: false))
            }
        }
        return paths.sorted()
    }
}
