import Foundation

/// Compteurs cumulés d'une session Codex (`total_token_usage`). L'entrée comprend le cache lu, la sortie le raisonnement.
struct CodexTotals: Equatable, Sendable {
    var input = 0
    var cached = 0
    var output = 0
    var cacheWrite = 0

    /// Ce qui s'est ajouté depuis `previous`. Un compteur qui recule : nouvelle base, tout est compté.
    func delta(since previous: Self?) -> TokenCounts {
        var change = self
        if let previous, input >= previous.input, cached >= previous.cached, output >= previous.output, cacheWrite >= previous.cacheWrite {
            change = Self(input: input - previous.input, cached: cached - previous.cached,
                          output: output - previous.output, cacheWrite: cacheWrite - previous.cacheWrite)
        }
        // Même partage que pour Claude : entrée hors cache, puis cache à part.
        return TokenCounts(input: max(change.input - change.cached, 0), output: change.output,
                           cacheCreation: change.cacheWrite, cacheRead: change.cached)
    }
}

/// Lit seulement deux sortes de lignes des journaux de Codex : `turn_context` (le modèle) et `token_count`
/// (compteurs et limites). Les autres, qui contiennent les conversations, ne sont jamais décodées.
enum CodexLineParser {
    enum Event: Equatable, Sendable {
        case model(String)
        /// `timestamp` en secondes depuis 1970.
        case tokens(timestamp: Double?, total: CodexTotals?, limits: CodexLimits?)
    }

    private struct Line: Decodable {
        struct Payload: Decodable {
            var type: String?
            var model: String?
            var info: Info?
            var rate_limits: RateLimits?
        }
        struct Info: Decodable { var total_token_usage: Usage? }
        struct Usage: Decodable {
            var input_tokens: Int?
            var cached_input_tokens: Int?
            var output_tokens: Int?
            var cache_write_input_tokens: Int?
        }
        struct RateLimits: Decodable {
            var limit_id: String?
            var primary: Window?
            var secondary: Window?
            var plan_type: String?
        }
        struct Window: Decodable {
            var used_percent: Double?
            var window_minutes: Int?
            var resets_at: Double?
        }
        var timestamp: String?
        var type: String?
        var payload: Payload?
    }

    private static let tokenNeedle = Array(#""type":"token_count""#.utf8)
    private static let contextNeedle = Array(#""type":"turn_context""#.utf8)
    /// Ces lignes font moins de quelques Ko : une ligne plus longue est un message, ignoré sans décodage.
    static let maximumLength = 64 * 1024

    static func parse(_ line: UnsafeRawBufferPointer) -> Event? {
        guard line.count <= maximumLength, let base = line.baseAddress else { return nil }
        let isTokens = memmem(base, line.count, tokenNeedle, tokenNeedle.count) != nil
        guard isTokens || memmem(base, line.count, contextNeedle, contextNeedle.count) != nil else { return nil }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        guard let decoded = try? JSONDecoder().decode(Line.self, from: data), let payload = decoded.payload else { return nil }

        if decoded.type == "turn_context" {
            guard let model = payload.model, !model.isEmpty else { return nil }
            return .model(model)
        }
        guard decoded.type == "event_msg", payload.type == "token_count" else { return nil }
        let timestamp = decoded.timestamp.flatMap(UsageLineParser.date)
        let total = payload.info?.total_token_usage.map {
            CodexTotals(input: $0.input_tokens ?? 0, cached: $0.cached_input_tokens ?? 0,
                        output: $0.output_tokens ?? 0, cacheWrite: $0.cache_write_input_tokens ?? 0)
        }
        return .tokens(timestamp: timestamp?.timeIntervalSince1970, total: total,
                       limits: timestamp.flatMap { limits(payload.rate_limits, readAt: $0) })
    }

    /// nil sans fenêtre lisible. Seules les limites générales de Codex comptent (`limit_id` « codex » ou absent).
    private static func limits(_ limits: Line.RateLimits?, readAt: Date) -> CodexLimits? {
        guard let limits, limits.limit_id == nil || limits.limit_id == "codex" else { return nil }
        let windows = [limits.primary, limits.secondary].compactMap { window -> CodexLimits.Window? in
            guard let window, let used = window.used_percent, (0...100).contains(used),
                  let minutes = window.window_minutes, minutes > 0 else { return nil }
            return CodexLimits.Window(used: used, minutes: minutes,
                                      resetsAt: window.resets_at.map(Date.init(timeIntervalSince1970:)))
        }
        guard !windows.isEmpty else { return nil }
        return CodexLimits(windows: windows.sorted { $0.minutes < $1.minutes }, plan: limits.plan_type, readAt: readAt)
    }
}

/// Avancement de lecture d'un journal Codex : ce qu'il faut pour reprendre après la dernière ligne lue.
struct CodexFileState: Equatable, Sendable {
    var inode: UInt64
    var size: Int64
    var modified: Double
    var offset: Int64
    /// Modèle du dernier `turn_context`.
    var model: String?
    var total: CodexTotals?
    /// Un relevé par événement qui fait avancer les compteurs, attribué au modèle en cours.
    var records: [UsageRecord] = []
    /// Dernières limites du fichier.
    var limits: CodexLimits?
    var lastActivity: Double?
}

enum CodexLogScanner {
    /// Lit ce qui a été ajouté depuis `previous`, ou tout le fichier s'il a été remplacé ou réécrit.
    static func scan(path: String, previous: CodexFileState?) throws -> CodexFileState {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let size = Int64(info.st_size)
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        let inode = UInt64(info.st_ino)

        var state = CodexFileState(inode: inode, size: size, modified: modified, offset: 0)
        if let previous, previous.inode == inode {
            if previous.size == size, previous.modified == modified { return previous }
            if size > previous.size, LogFileScanner.endsLine(descriptor, at: previous.offset) {
                state = previous
                (state.size, state.modified) = (size, modified)
            }
        }

        state.offset = try LogFileScanner.readLines(descriptor, from: state.offset) { line, offset in
            switch CodexLineParser.parse(line) {
            case .model(let model)?:
                state.model = model
            case .tokens(let timestamp, let total, let limits)?:
                if let timestamp { state.lastActivity = max(state.lastActivity ?? timestamp, timestamp) }
                if let limits { state.limits = limits }
                guard let total else { return }
                let counts = total.delta(since: state.total)
                state.total = total
                guard counts != TokenCounts() else { return }
                state.records.append(UsageRecord(messageKey: UInt64(offset), requestKey: nil,
                                                 model: state.model ?? String(localized: "Modèle inconnu"),
                                                 timestamp: timestamp, counts: counts))
            case nil:
                break
            }
        }
        return state
    }
}
