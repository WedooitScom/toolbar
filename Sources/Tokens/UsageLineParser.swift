import CryptoKit
import Foundation

/// Extrait les compteurs d'une ligne JSONL de Claude Code.
enum UsageLineParser {
    private struct Line: Decodable {
        struct Message: Decodable {
            var id: String?
            var model: String?
            var usage: Usage?
        }
        struct Usage: Decodable {
            var input_tokens: Int?
            var output_tokens: Int?
            var cache_creation_input_tokens: Int?
            var cache_read_input_tokens: Int?
        }
        var type: String?
        var timestamp: String?
        var requestId: String?
        var message: Message?
    }

    private static let usageNeedle = Array(#""usage""#.utf8)
    private static let assistantNeedle = Array(#""assistant""#.utf8)

    /// `fallbackID` identifie la ligne quand `message.id` manque, pour ne pas fusionner des réponses distinctes.
    static func parse(_ line: UnsafeRawBufferPointer, fallbackID: @autoclosure () -> String) -> UsageRecord? {
        // Filtre d'octets : évite de décoder les lignes (parfois de plusieurs Mo) sans compteurs.
        guard contains(line, usageNeedle), contains(line, assistantNeedle),
              let base = line.baseAddress else { return nil }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        guard let decoded = try? JSONDecoder().decode(Line.self, from: data),
              decoded.type == "assistant",
              let message = decoded.message, let usage = message.usage,
              let model = message.model, model != "<synthetic>" else { return nil }
        return UsageRecord(
            messageKey: fingerprint(message.id ?? fallbackID()),
            requestKey: decoded.requestId.map(fingerprint),
            model: model,
            timestamp: decoded.timestamp.flatMap(date)?.timeIntervalSince1970,
            counts: TokenCounts(input: usage.input_tokens ?? 0,
                                output: usage.output_tokens ?? 0,
                                cacheCreation: usage.cache_creation_input_tokens ?? 0,
                                cacheRead: usage.cache_read_input_tokens ?? 0))
    }

    static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }

    static func fingerprint(_ text: String) -> UInt64 {
        SHA256.hash(data: Data(text.utf8)).prefix(8).reduce(0) { $0 << 8 | UInt64($1) }
    }

    private static func contains(_ line: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let base = line.baseAddress else { return false }
        return memmem(base, line.count, needle, needle.count) != nil
    }
}
