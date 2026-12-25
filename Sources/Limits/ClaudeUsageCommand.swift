import Foundation

enum LimitsError: Error, Equatable {
    case notFound
    case launch(String)
    case timedOut
    case exit(Int32)
    case unreadable

    var message: String {
        switch self {
        case .notFound: String(localized: "Claude Code introuvable. Indiquez son chemin dans les réglages.")
        case .launch(let detail): String(localized: "Claude Code n’a pas pu être lancé : \(detail)")
        case .timedOut: String(localized: "Claude Code n’a pas répondu à temps.")
        case .exit(let status): String(localized: "Claude Code a échoué (code \(status)). Vérifiez que vous y êtes connecté.")
        case .unreadable: String(localized: "Format de réponse inconnu.")
        }
    }
}

/// Lance `claude -p "/usage"`, qui n'envoie aucun message et ne consomme aucun token.
/// L'app ne lit jamais les identifiants de Claude Code.
struct ClaudeUsageCommand: Sendable {
    static let pathKey = "claudePath"
    static let arguments = ["-p", "/usage", "--output-format", "json", "--no-session-persistence", "--setting-sources", ""]

    static var usualPaths: [String] {
        ["/opt/homebrew/bin/claude", "/usr/local/bin/claude", NSHomeDirectory() + "/.local/bin/claude"]
    }

    var candidates: [String]
    var timeout: TimeInterval = 30
    var folder = URL.cachesDirectory.appending(path: "com.nicolasdeloyer.toolbar/claude-usage")

    /// Le chemin réglé, s'il y en a un, est le seul essayé.
    static func configured(path: String? = UserDefaults.standard.string(forKey: pathKey)) -> Self {
        let path = (path ?? "").trimmingCharacters(in: .whitespaces)
        return Self(candidates: path.isEmpty ? usualPaths : [(path as NSString).expandingTildeInPath])
    }

    var executable: String? { candidates.first(where: FileManager.default.isExecutableFile) }

    func limits(now: Date = .now) async throws(LimitsError) -> SubscriptionLimits {
        let output = try await run()
        struct Reply: Decodable {
            var is_error: Bool?
            var result: String?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: output), reply.is_error != true,
              let limits = SubscriptionLimits(usageText: reply.result ?? "", now: now) else { throw .unreadable }
        return limits
    }

    private func run() async throws(LimitsError) -> Data {
        guard let executable else { throw .notFound }
        let result: Result<Data, LimitsError> = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(returning: launch(executable)) }
        }
        return try result.get()
    }

    private func launch(_ executable: String) -> Result<Data, LimitsError> {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = Self.arguments
        // Dossier vide : Claude Code n'y trouve aucun projet à charger.
        process.currentDirectoryURL = folder
        process.environment = [
            "HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8", "DISABLE_AUTOUPDATER": "1",
        ]
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try process.run()
        } catch {
            return .failure(.launch(error.localizedDescription))
        }
        let pid = process.processIdentifier
        let watchdog = DispatchWorkItem { if process.isRunning { kill(pid, SIGKILL) } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        if process.terminationReason == .uncaughtSignal { return .failure(.timedOut) }
        return process.terminationStatus == 0 ? .success(data) : .failure(.exit(process.terminationStatus))
    }
}
