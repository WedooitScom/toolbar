import Foundation
import Testing
@testable import ToolbarKit

/// Catalogues de l'app, lus dans le dépôt : les tests n'ont pas d'app hôte.
private let appFolder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "App")

private struct Catalog: Decodable {
    struct Entry: Decodable { var localizations: [String: Localization]? }
    struct Localization: Decodable {
        struct Unit: Decodable { var state: String; var value: String }
        struct Variations: Decodable { var plural: [String: Localization]? }
        var stringUnit: Unit?
        var variations: Variations?
        /// Toutes les formes : la valeur simple, ou chaque cas du pluriel.
        var units: [Unit] { [stringUnit].compactMap(\.self) + (variations?.plural?.values.flatMap(\.units) ?? []) }
    }
    var sourceLanguage: String
    var strings: [String: Entry]

    static func load(_ name: String) throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: appFolder.appending(path: name)))
    }
}

/// `%@`, `%lld`, `%d`… dans l'ordre ; `%%` n'est pas un argument.
private func arguments(_ text: String) -> [String] {
    let pattern = /%(?:\d+\$)?(lld|ld|d|@|f)/
    return text.matches(of: pattern).map { String($0.output.1) }.sorted()
}

struct LocalizationTests {
    @Test(arguments: ["Localizable.xcstrings", "InfoPlist.xcstrings"])
    func everyKeyIsTranslated(file: String) throws {
        let catalog = try Catalog.load(file)
        #expect(catalog.sourceLanguage == "fr")
        #expect(!catalog.strings.isEmpty)
        for (key, entry) in catalog.strings {
            let units = entry.localizations?["en"]?.units ?? []
            #expect(!units.isEmpty, "Sans anglais : \(key)")
            for unit in units {
                #expect(unit.state == "translated" && !unit.value.isEmpty, "\(key)")
                // Info.plist : la clé est un nom, pas un texte à formater.
                if file == "Localizable.xcstrings" { #expect(arguments(unit.value) == arguments(key), "\(key) → \(unit.value)") }
            }
        }
    }

    @Test func infoPlistTextsAreLocalized() throws {
        let keys = Set(try Catalog.load("InfoPlist.xcstrings").strings.keys)
        #expect(keys == ["NSLocalNetworkUsageDescription", "NSRemindersFullAccessUsageDescription"])
    }

    /// Garde-fou partiel : chaque `String(localized: "…")` sans interpolation a sa clé au catalogue.
    @Test func plainLocalizedStringsAreInCatalog() throws {
        let keys = Set(try Catalog.load("Localizable.xcstrings").strings.keys)
        let sources = appFolder.deletingLastPathComponent().appending(path: "Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        let pattern = /String\(localized: "((?:[^"\\]|\\[^(])*)"\)/
        var checked = 0
        for case let file as URL in files where file.pathExtension == "swift" {
            for match in try String(contentsOf: file, encoding: .utf8).matches(of: pattern) {
                let key = String(match.output.1).replacingOccurrences(of: #"\u{202F}"#, with: "\u{202F}")
                #expect(keys.contains(key), "\(file.lastPathComponent) : \(key)")
                checked += 1
            }
        }
        #expect(checked > 100)
    }

    /// Hors de l'app, le français reste la langue : les textes des autres tests ne changent pas.
    @Test func testsKeepFrench() {
        #expect(!AppLanguage.isEnglish)
        #expect(Format.locale.identifier == "fr_FR")
        #expect(String(localized: "Aujourd’hui") == "Aujourd’hui")
    }
}

struct AppLanguageTests {
    @Test func storesAndClearsAppleLanguages() {
        let defaults = MemoryDefaults()
        #expect(AppLanguage.stored(in: defaults, domain: "test") == .system)
        AppLanguage.store(.english, in: defaults)
        #expect(defaults.object(forKey: AppLanguage.key) as? [String] == ["en"])
        #expect(AppLanguage.stored(in: defaults, domain: "test") == .english)
        AppLanguage.store(.french, in: defaults)
        #expect(defaults.object(forKey: AppLanguage.key) as? [String] == ["fr"])
        #expect(AppLanguage.stored(in: defaults, domain: "test") == .french)
        // « Système » retire la clé : la liste du système reprend la main.
        AppLanguage.store(.system, in: defaults)
        #expect(defaults.object(forKey: AppLanguage.key) == nil)
        #expect(AppLanguage.stored(in: defaults, domain: "test") == .system)
    }

    @Test func readsRegionalVariantsAndIgnoresOthers() {
        let defaults = MemoryDefaults()
        defaults.set(["en-GB", "fr-FR"], forKey: AppLanguage.key)
        #expect(AppLanguage.stored(in: defaults, domain: "test") == .english)
        defaults.set(["fr-BE"], forKey: AppLanguage.key)
        #expect(AppLanguage.stored(in: defaults, domain: "test") == .french)
        defaults.set(["de-DE"], forKey: AppLanguage.key)
        #expect(AppLanguage.stored(in: defaults, domain: "test") == .system)
        #expect(AppLanguage.stored(in: defaults, domain: nil) == .system)
    }

    /// Choix propre à chaque Mac.
    @MainActor @Test func languageIsNotSynced() {
        #expect(!SyncedSettings.defaultsKeys.contains(AppLanguage.key))
    }
}
