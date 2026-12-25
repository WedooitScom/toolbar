import AppKit

/// Langue de l'interface, propre à ce Mac (jamais synchronisée). Le choix est écrit dans `AppleLanguages`
/// du domaine de l'app : Foundation le lit au lancement, pour les textes comme pour les formats de date.
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system, french = "fr", english = "en"

    static let key = "AppleLanguages"

    var id: String { rawValue }

    /// Choix enregistré dans `domain`. Les valeurs du domaine global (langues du système) ne comptent pas.
    static func stored(in defaults: UserDefaults, domain: String?) -> AppLanguage {
        guard let domain, let languages = defaults.persistentDomain(forName: domain)?[key] as? [String],
              let first = languages.first else { return .system }
        if first.hasPrefix("en") { return .english }
        if first.hasPrefix("fr") { return .french }
        return .system
    }

    /// « Système » retire la clé : la liste du système reprend la main.
    static func store(_ language: AppLanguage, in defaults: UserDefaults) {
        if language == .system {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set([language.rawValue], forKey: key)
        }
    }

    /// Choix au lancement de ce processus : la langue affichée ne change qu'au prochain lancement.
    @MainActor static let atLaunch = stored(in: .standard, domain: Bundle.main.bundleIdentifier)

    /// Anglais seulement si l'app le fournit et qu'il est choisi. Hors de l'app (tests), le français reste la langue.
    static let isEnglish = Bundle.main.localizations.contains("fr") && Bundle.main.preferredLocalizations.first == "en"

    /// Formats de date et de nombre : ceux de la langue affichée, avec la région du Mac.
    static let locale: Locale = isEnglish
        ? Locale(identifier: "en_" + (Locale.current.region?.identifier ?? "US"))
        : Locale(identifier: "fr_FR")

    /// Relance propre : un processus détaché attend la fin de celui-ci (notes enregistrées), puis rouvre l'app.
    @MainActor static func relaunch(bundle: URL = Bundle.main.bundleURL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"",
                             "sh", String(ProcessInfo.processInfo.processIdentifier), bundle.path]
        do {
            try process.run()
            NSApp.terminate(nil)
        } catch {
            NSSound.beep()
        }
    }
}
