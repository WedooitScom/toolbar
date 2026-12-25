import CryptoKit
import Foundation

/// Fusion des notes, note par note. `base` : date de modification de chaque note à la dernière synchronisation
/// réussie sur ce Mac. Une note changée d'un seul côté l'emporte, quelle que soit l'heure des horloges ;
/// changée des deux côtés, la plus récente gagne et l'autre texte devient une copie « conflit ».
enum NotesMerge {
    static let tombstoneLifetime: TimeInterval = 30 * 86_400

    static func merge(local: [Note], remote: [Note], base: [UUID: Date], now: Date) -> [Note] {
        RecordMerge.merge(local: local, remote: remote, base: base, now: now) { winner, loser in
            guard loser.text != winner.text, !loser.text.isEmpty else { return nil }
            // Identifiant déterministe : deux Macs qui fusionnent le même conflit créent la même copie.
            var copy = loser
            copy.id = conflictID(loser)
            copy.isConflict = true
            copy.order = winner.order
            return copy
        }
    }

    static func conflictID(_ note: Note) -> UUID {
        let digest = SHA256.hash(data: Data("\(note.id.uuidString)|\(note.modified.timeIntervalSince1970)|\(note.text)".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// Fiche fusionnable : notes et tâches de Toolbar.
protocol MergeRecord: Identifiable, Equatable where ID: Hashable & Comparable {
    var modified: Date { get }
    var deleted: Date? { get }
    var order: Int { get }
    /// Départage deux versions modifiées au même instant.
    var weight: Int { get }
}

extension Note: MergeRecord {
    var weight: Int { text.count }
}

enum RecordMerge {
    /// Fusion fiche par fiche. `base` : date de modification de chaque fiche à la dernière synchronisation réussie ici.
    /// Changée d'un seul côté : ce côté gagne, quelles que soient les horloges. Des deux côtés : la plus récente gagne,
    /// un contenu l'emporte sur une suppression, et `conflict` peut garder l'autre version en copie.
    static func merge<R: MergeRecord>(local: [R], remote: [R], base: [R.ID: Date], now: Date,
                                      conflict: (_ winner: R, _ loser: R) -> R? = { _, _ in nil }) -> [R] {
        let locals = Dictionary(local.map { ($0.id, $0) }) { $1 }
        let remotes = Dictionary(remote.map { ($0.id, $0) }) { $1 }
        var merged: [R] = []
        for id in Set(locals.keys).union(remotes.keys) {
            let synced = base[id]
            switch (locals[id], remotes[id]) {
            case let (l?, nil):
                // Absente du fichier alors qu'elle y était, et inchangée ici : sa suppression y a expiré.
                if synced == nil || l.modified != synced { merged.append(l) }
            case let (nil, r?):
                if synced == nil || r.modified != synced { merged.append(r) }
            case let (l?, r?):
                merged.append(contentsOf: resolve(l, r, synced: synced, conflict: conflict))
            case (nil, nil):
                break
            }
        }
        let limit = now.addingTimeInterval(-NotesMerge.tombstoneLifetime)
        return merged.filter { ($0.deleted ?? .distantFuture) >= limit }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    private static func resolve<R: MergeRecord>(_ local: R, _ remote: R, synced: Date?, conflict: (R, R) -> R?) -> [R] {
        if local == remote { return [local] }
        let localChanged = synced == nil || local.modified != synced
        let remoteChanged = synced == nil || remote.modified != synced
        if localChanged && !remoteChanged { return [local] }
        if remoteChanged && !localChanged { return [remote] }
        switch (local.deleted, remote.deleted) {
        case (nil, _?): return [local]
        case (_?, nil): return [remote]
        case (_?, _?): return [newer(local, remote)]
        case (nil, nil): break
        }
        let winner = newer(local, remote)
        let loser = winner == local ? remote : local
        return [winner] + [conflict(winner, loser)].compactMap(\.self)
    }

    private static func newer<R: MergeRecord>(_ a: R, _ b: R) -> R {
        a.modified == b.modified ? (a.weight >= b.weight ? a : b) : (a.modified > b.modified ? a : b)
    }
}
