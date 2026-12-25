import Foundation

/// Préférences de UserDefaults et connexions du Trousseau, lues et écrites pour la synchronisation.
@MainActor
final class AppSyncedValues: SyncedValues {
    private let defaults: UserDefaults
    private let google: any CredentialStore
    private let lastfm: any LastFMStore
    /// Après application : clés modifiées, pour que les modèles relisent leurs valeurs.
    var onApplied: (Set<String>) -> Void = { _ in }

    init(defaults: UserDefaults = .standard, google: any CredentialStore = KeychainCredentialStore(),
         lastfm: any LastFMStore = KeychainLastFMStore()) {
        (self.defaults, self.google, self.lastfm) = (defaults, google, lastfm)
    }

    func values(secrets: Bool) -> [String: Data?] {
        var values: [String: Data?] = [:]
        // updateValue : une valeur absente reste une clé, avec nil.
        for key in SyncedSettings.defaultsKeys { values.updateValue(SyncedSettings.encode(defaults.object(forKey: key)), forKey: key) }
        guard secrets else { return values }
        // Un Trousseau illisible n'est pas pris pour une déconnexion : la clé est laissée de côté.
        do {
            values.updateValue(try google.load().flatMap { try? JSONEncoder().encode($0) }, forKey: SyncedSettings.googleKey)
        } catch {}
        do {
            values.updateValue(try lastfm.load().flatMap { try? JSONEncoder().encode($0) }, forKey: SyncedSettings.lastfmKey)
        } catch {}
        return values
    }

    func apply(_ values: [String: Data?]) {
        var applied = Set<String>()
        for (key, data) in values {
            switch key {
            case SyncedSettings.googleKey:
                guard let data, let credentials = try? JSONDecoder().decode(GoogleCredentials.self, from: data) else {
                    // Rien à effacer côté Google : la marque de suppression vide seulement le jeton.
                    continue
                }
                guard (try? google.save(credentials)) != nil else { continue }
            case SyncedSettings.lastfmKey:
                let credentials = data.flatMap { try? JSONDecoder().decode(LastFMCredentials.self, from: $0) }
                guard data == nil || credentials != nil, (try? lastfm.save(credentials)) != nil else { continue }
            default:
                guard SyncedSettings.defaultsKeys.contains(key) else { continue }
                if let value = SyncedSettings.decode(data) { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            applied.insert(key)
        }
        if !applied.isEmpty { onApplied(applied) }
    }
}
