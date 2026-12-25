import Foundation

/// Avancement de lecture d'un fichier et compteurs déjà extraits.
struct LogFileState: Codable, Equatable, Sendable {
    var inode: UInt64
    var size: Int64
    var modified: Double
    /// Position juste après la dernière ligne complète lue.
    var offset: Int64
    var records: [UsageRecord]
}

enum LogFileScanner {
    private static let chunkSize = 1 << 20

    /// Lit ce qui a été ajouté depuis `previous`, ou tout le fichier s'il a été remplacé ou réécrit.
    static func scan(path: String, previous: LogFileState?) throws -> LogFileState {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let size = Int64(info.st_size)
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        let inode = UInt64(info.st_ino)

        var start: Int64 = 0
        var deduplicator = UsageDeduplicator()
        if let previous, previous.inode == inode {
            if previous.size == size, previous.modified == modified { return previous }
            if size > previous.size, endsLine(descriptor, at: previous.offset) {
                start = previous.offset
                previous.records.forEach { deduplicator.add($0) }
            }
        }

        let end = try readLines(descriptor, from: start) { line, offset in
            if let record = UsageLineParser.parse(line, fallbackID: "\(path):\(offset)") {
                deduplicator.add(record)
            }
        }
        return LogFileState(inode: inode, size: size, modified: modified, offset: end,
                            records: Array(deduplicator.records.values))
    }

    /// Une reprise n'est valable que si elle tombe toujours juste après un saut de ligne.
    private static func endsLine(_ descriptor: Int32, at offset: Int64) -> Bool {
        guard offset > 0 else { return true }
        var byte: UInt8 = 0
        return pread(descriptor, &byte, 1, offset - 1) == 1 && byte == UInt8(ascii: "\n")
    }

    /// Appelle `body` pour chaque ligne terminée et renvoie la position de fin de la dernière.
    /// Une ligne finale sans saut de ligne est en cours d'écriture : elle sera relue plus tard.
    private static func readLines(_ descriptor: Int32, from start: Int64,
                                  body: (UnsafeRawBufferPointer, Int64) -> Void) throws -> Int64 {
        var capacity = chunkSize
        var buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 1)
        defer { buffer.deallocate() }
        var filled = 0
        var consumed = start

        while true {
            if filled == capacity {
                let larger = UnsafeMutableRawPointer.allocate(byteCount: capacity * 2, alignment: 1)
                larger.copyMemory(from: buffer, byteCount: filled)
                buffer.deallocate()
                buffer = larger
                capacity *= 2
            }
            let count = pread(descriptor, buffer + filled, capacity - filled, off_t(consumed) + off_t(filled))
            if count < 0 {
                if errno == EINTR { continue }
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
            if count == 0 { return consumed }

            var searchFrom = filled
            var lineStart = 0
            filled += count
            while let newline = memchr(buffer + searchFrom, 0x0A, filled - searchFrom) {
                let lineEnd = newline - UnsafeMutableRawPointer(buffer)
                autoreleasepool {
                    body(UnsafeRawBufferPointer(start: buffer + lineStart, count: lineEnd - lineStart),
                         consumed + Int64(lineStart))
                }
                lineStart = lineEnd + 1
                searchFrom = lineStart
            }
            if lineStart > 0 {
                filled -= lineStart
                memmove(buffer, buffer + lineStart, filled)
                consumed += Int64(lineStart)
            }
        }
    }
}
