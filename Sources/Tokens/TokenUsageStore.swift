import Foundation

/// Lit les logs locaux de Claude Code, hors du main actor, avec un cache incrémental par fichier.
actor TokenUsageStore {
    private struct DiskCache: Codable {
        static let currentVersion = 1
        var version = currentVersion
        /// Clé : empreinte du chemin, pour ne pas écrire de nom de projet dans le cache.
        var files: [String: LogFileState] = [:]
    }

    private static let maxConcurrentFiles = 4

    private let roots: [URL]
    private let cacheURL: URL?
    private var files: [String: LogFileState]?

    init(roots: [URL] = TokenUsageStore.defaultRoots, cacheURL: URL? = TokenUsageStore.defaultCacheURL) {
        self.roots = roots
        self.cacheURL = cacheURL
    }

    static var defaultRoots: [URL] {
        let home = URL.homeDirectory
        return [home.appending(path: ".claude/projects"), home.appending(path: ".config/claude/projects")]
    }

    static var defaultCacheURL: URL {
        URL.applicationSupportDirectory.appending(path: "com.nicolasdeloyer.toolbar/token-cache.json")
    }

    func refresh(now: Date = .now, calendar: Calendar = .current) async -> UsageSnapshot {
        let previous = files ?? loadCache()
        let paths = logPaths()
        var current: [String: LogFileState] = [:]

        await withTaskGroup(of: (String, LogFileState?).self) { group in
            var remaining = paths.makeIterator()
            func addNext() {
                guard let path = remaining.next() else { return }
                let key = String(UsageLineParser.fingerprint(path), radix: 16)
                let state = previous[key]
                group.addTask(priority: .utility) {
                    // Fichier illisible à cet instant : on garde les derniers compteurs connus.
                    (key, (try? LogFileScanner.scan(path: path, previous: state)) ?? state)
                }
            }
            for _ in 0..<Self.maxConcurrentFiles { addNext() }
            for await (key, state) in group {
                current[key] = state
                addNext()
            }
        }

        files = current
        if current != previous { saveCache(current) }

        var deduplicator = UsageDeduplicator()
        for key in current.keys.sorted() {
            current[key]?.records.forEach { deduplicator.add($0) }
        }
        return .make(records: deduplicator.resolved(), fileCount: paths.count, now: now, calendar: calendar)
    }

    private func logPaths() -> [String] {
        var paths = Set<String>()
        for root in roots {
            let resolved = root.resolvingSymlinksInPath()
            guard let enumerator = FileManager.default.enumerator(at: resolved, includingPropertiesForKeys: nil) else {
                continue
            }
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                paths.insert(url.path(percentEncoded: false))
            }
        }
        return paths.sorted()
    }

    private func loadCache() -> [String: LogFileState] {
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL),
              let cache = try? JSONDecoder().decode(DiskCache.self, from: data),
              cache.version == DiskCache.currentVersion else { return [:] }
        return cache.files
    }

    /// Le cache est facultatif : en cas d'échec, le prochain lancement relira les logs.
    private func saveCache(_ files: [String: LogFileState]) {
        guard let cacheURL, let data = try? JSONEncoder().encode(DiskCache(files: files)) else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
    }
}
