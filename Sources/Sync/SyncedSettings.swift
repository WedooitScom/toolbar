import CryptoKit
import Foundation

/// Un réglage synchronisé : valeur (liste de propriétés sérialisée, nil si supprimée) et date de modification.
struct SettingEntry: Equatable, Codable, Sendable {
    var value: Data?
    var modified: Date
}

/// Contenu de settings.toolbar : réglages, connexions et déclarations « en cours » de la KEF.
struct SettingsDocument: Equatable, Codable, Sendable {
    var entries: [String: SettingEntry] = [:]
}

/// Ce qui est partagé entre les Macs. Le reste est propre à chaque Mac.
enum SyncedSettings {
    /// Préférences synchronisées. Restent locales : sortie audio, sortie exclusive, volume du Mac, adresse de l'enceinte,
    /// chemin de `claude`, affichage de la languette, conservation et pause du presse-papiers, rappels déjà montrés, réunions ignorées,
    /// ouverture de session, autorisation de notifier, historique du presse-papiers, file d'envoi Last.fm.
    /// Les connexions Google et Last.fm sont synchronisées à part (`googleKey`, `lastfmKey`).
    @MainActor static var defaultsKeys: [String] { [
        RadioFavorites.key, GlassAppearance.transparencyKey, GlassAppearance.tintKey, AppModel.weatherPlaceKey,
        LimitAlerts.thresholdKey, LimitAlerts.Kind.session.enabledKey, LimitAlerts.Kind.week.enabledKey,
        LimitAlerts.Kind.codexSession.enabledKey, LimitAlerts.Kind.codexWeek.enabledKey,
        ReminderPlan.enabledKey, ReminderPlan.leadKey, ReminderPlan.videoOnlyKey,
        ClipboardStore.excludedKey, MusicModel.badgeKey, "lastfmEnabled", "lastfmMac", "lastfmKef",
    ] + BarSettings.keys }
    static let googleKey = "secret.google"
    static let lastfmKey = "secret.lastfm"
    static let claimPrefix = "state.kefClaim."

    /// Empreinte d'une valeur : l'état local garde ceci, jamais la valeur, secrets compris.
    static func fingerprint(_ value: Data?) -> Data? {
        value.map { Data(SHA256.hash(data: $0)) }
    }

    static func encode(_ value: Any?) -> Data? {
        guard let value else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    static func decode(_ data: Data?) -> Any? {
        data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
    }

    /// Fusion réglage par réglage : le dernier modifié gagne. `local` : valeurs actuelles des clés que ce Mac gère ;
    /// `base` : empreintes des valeurs à la dernière synchronisation ; `stamps` : heure des changements observés ici.
    /// Une valeur jamais changée ici depuis le lancement compte comme très ancienne : un Mac neuf ne remplace pas
    /// les réglages des autres par ses valeurs par défaut. Renvoie le document fusionné et les valeurs à appliquer ici.
    static func merge(local: [String: Data?], base: [String: Data?], stamps: [String: Date],
                      remote: SettingsDocument) -> (document: SettingsDocument, apply: [String: Data?]) {
        var document = remote
        var apply: [String: Data?] = [:]
        for (key, mine) in local {
            let known = base[key] ?? nil
            let theirs = remote.entries[key]
            let localDate = stamps[key] ?? .distantPast
            let localChanged = fingerprint(mine) != known
            let remoteChanged = theirs.map { fingerprint($0.value) != known } ?? false
            let keepMine: Bool
            switch (localChanged, remoteChanged) {
            case (_, false): keepMine = theirs == nil ? mine != nil : localChanged
            case (false, true): keepMine = false
            case (true, true): keepMine = localDate >= (theirs?.modified ?? .distantPast) && localDate != .distantPast
            }
            if keepMine {
                document.entries[key] = SettingEntry(value: mine, modified: localDate)
            } else if let theirs, theirs.value != mine {
                apply[key] = theirs.value
            }
        }
        return (document, apply)
    }
}

/// Déclaration « en cours » d'un Mac pour la KEF, dans le fichier synchronisé.
struct KefClaim: Codable, Equatable, Sendable {
    var track: String
    var at: Date
}

enum KefOwnership {
    static let window: TimeInterval = 120

    /// Le Mac qui a déclaré ce morceau en premier dans les 2 dernières minutes l'envoie seul à Last.fm.
    /// Un autre Mac a déjà déclaré ce morceau il y a moins de 2 minutes : ce Mac ne l'annonce pas.
    static func claimedByOther(_ track: String, claims: [String: KefClaim], machine: String, now: Date) -> Bool {
        claims.contains { $0.key != machine && $0.value.track == track && abs(now.timeIntervalSince($0.value.at)) < window }
    }

    /// À l'envoi de l'écoute : la plus ancienne déclaration récente de ce morceau l'emporte, puis l'identifiant du Mac.
    static func owner(of track: String, claims: [String: KefClaim], now: Date) -> String? {
        claims.filter { $0.value.track == track && abs(now.timeIntervalSince($0.value.at)) < 3600 }
            .min { ($0.value.at, $0.key) < ($1.value.at, $1.key) }?.key
    }
}
