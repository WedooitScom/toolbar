import AppKit
import SwiftUI
import Testing
@testable import ToolbarKit

private let outputFolder = ProcessInfo.processInfo.environment["SETTINGS_SNAPSHOT_DIR"]
private let sourceFolder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")

/// Modèle fictif : rien n'est lancé, ni compte, ni Trousseau, ni réseau, ni préférences de l'app.
@MainActor
private func sampleModel(in root: URL) throws -> AppModel {
    try FileManager.default.createDirectory(at: root.appending(path: "CloudDocs"), withIntermediateDirectories: true)
    let defaults = MemoryDefaults(), notes = NotesModel(vault: nil)
    let synced = AppSyncedValues(defaults: defaults, google: SyncGoogleStore(), lastfm: SyncLastFMStore())
    var panel = PanelState()
    panel.weather.place = WeatherPlace(id: 1, name: "Ville fictive", detail: "Région fictive", latitude: 0, longitude: 0)
    return AppModel(
        panel: panel, music: sampleMusic(), notifier: FakeNotifier(), clipboard: ClipboardStore(defaults: defaults, storage: nil),
        shelf: ShelfStore(defaults: defaults, storage: nil), notes: notes, syncedValues: synced,
        sync: SyncEngine(folder: CloudFolder(url: root.appending(path: "CloudDocs/Toolbar")), keys: MemorySyncKeyStore(), notes: notes,
                         synced: synced, defaults: defaults, stateFile: root.appending(path: "state.json"), iterations: 1000),
        tasks: TasksModel(local: LocalTaskStore(notes: notes), reminders: FakeTaskStore(), defaults: defaults,
                          access: { .notDetermined }, requestAccess: { .denied }),
        reminderStore: RemindersTaskStore(defaults: defaults))
}

@MainActor @Suite struct SettingsTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "toolbar-settings-\(UUID().uuidString)")

    private func tabs(_ defaults: UserDefaults = MemoryDefaults()) throws -> SettingsTabs {
        _ = NSApplication.shared
        return SettingsTabs(model: try sampleModel(in: root), defaults: defaults)
    }

    private func settle(_ window: NSWindow) async throws {
        for _ in 0..<5 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    private func fields(_ view: NSView) -> [NSTextField] {
        view.subviews.flatMap { [$0 as? NSTextField].compactMap(\.self).filter(\.isEditable) + fields($0) }
    }

    @Test func tabsHaveTitlesAndSymbols() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let items = try tabs().tabViewItems
        #expect(items.map(\.label) == ["Général", "Barre", "Alertes", "Volets", "Musique", "Comptes"])
        #expect(items.map { $0.viewController?.title } == items.map(\.label))
        #expect(items.allSatisfy { $0.image != nil })
    }

    /// Chaque section du dossier UI est dans un onglet, et un seul.
    @Test func everySectionIsInOneTab() throws {
        let files = try FileManager.default.contentsOfDirectory(at: sourceFolder.appending(path: "UI"), includingPropertiesForKeys: nil)
        let declared = try files.flatMap { try String(contentsOf: $0, encoding: .utf8).matches(of: /struct (\w+Section): View/).map { String($0.output.1) } }
        let source = try String(contentsOf: sourceFolder.appending(path: "UI/SettingsView.swift"), encoding: .utf8)
        let form = try #require(source.firstMatch(of: /(?s)Form \{(.*?)\.formStyle/)).output.1
        var layout: [String: [String]] = [:]
        for part in form.split(separator: "case .").dropFirst() {
            layout[String(part.prefix { $0 != ":" })] = part.matches(of: /(\w+Section)\(/).map { String($0.output.1) }
        }
        #expect(layout == [
            "general": ["GeneralSection", "AppearanceSection", "ClaudePathSection"],
            "bar": ["BarSection"],
            "alerts": ["AlertsSection", "ReminderSection"],
            "panels": ["TasksSection", "WeatherSection", "ClipboardSection", "ShelfSection"],
            "music": ["MusicSection", "LastFMSection"],
            "accounts": ["GoogleAccountSection", "SyncSection"],
        ])
        #expect(layout.values.flatMap(\.self).sorted() == declared.sorted())
    }

    @Test func remembersLastTabOnThisMac() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = MemoryDefaults()
        let first = try tabs(defaults), window = first.makeWindow()
        #expect(window.title == "Général" && SettingsTab.last(in: defaults) == .general)
        first.selectedTabViewItemIndex = 4
        #expect(window.title == "Musique" && SettingsTab.last(in: defaults) == .music)
        // Fenêtre recréée au lancement suivant.
        #expect(try tabs(defaults).makeWindow().title == "Musique")
        #expect(SettingsTab.last(in: defaults) == .music)
        #expect(!SyncedSettings.defaultsKeys.contains(SettingsTab.key))
    }

    @Test func unknownTabOpensGeneral() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = MemoryDefaults()
        defaults.set("inconnu", forKey: SettingsTab.key)
        #expect(try tabs(defaults).makeWindow().title == "Général")
    }

    /// Ouverture ciblée, fenêtre déjà créée ou non ; la taille ne bouge pas d'un onglet à l'autre.
    @Test func opensRequestedTabWithoutResizing() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let tabs = try tabs()
        tabs.select(.accounts)
        let window = tabs.makeWindow()
        #expect(window.title == "Comptes")
        try await settle(window)
        let frame = window.frame
        for tab in SettingsTab.allCases {
            tabs.select(tab)
            try await settle(window)
            #expect(window.title == tab.title && window.frame == frame)
        }
    }

    /// Les boutons des volets demandent l'onglet utile.
    @Test func drawerButtonsAskForTheirTab() throws {
        func requests(_ file: String) throws -> [String] {
            try String(contentsOf: sourceFolder.appending(path: "UI/\(file)"), encoding: .utf8)
                .matches(of: /openSettings\((.*?)\)/).map { String($0.output.1) }
        }
        #expect(try requests("WeatherDetail.swift") == [".panels"])
        #expect(try requests("DrawerView.swift") == [".accounts"])
        #expect(try requests("TabView.swift") == ["nil"])
    }

    /// Champ clair et champ secret, dans l'ordre d'affichage.
    @Test(arguments: [(SettingsTab.accounts, 0), (.accounts, 1), (.music, 2), (.music, 3)])
    func typingSurvivesTabChange(tab: SettingsTab, index: Int) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let tabs = try tabs()
        tabs.select(tab)
        let window = tabs.makeWindow()
        try await settle(window)
        let content = try #require(tabs.tabViewItems[tabs.selectedTabViewItemIndex].viewController?.view)
        try #require(fields(content).indices.contains(index))
        let field = fields(content)[index]
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("saisie-fictive", replacementRange: NSRange(location: 0, length: 0))
        try await settle(window)
        #expect(field.stringValue == "saisie-fictive")
        tabs.select(.general)
        try await settle(window)
        #expect(content.window == nil)
        tabs.select(tab)
        try await settle(window)
        #expect(fields(content)[index].stringValue == "saisie-fictive")
    }

    /// Chaque onglet en PNG, à la taille d'ouverture puis en entier. `PANEL_SNAPSHOT_LANGUAGE=en` : en anglais, à lancer seul.
    @Test(.enabled(if: outputFolder != nil), arguments: SettingsTab.allCases)
    func renderSettings(tab: SettingsTab) async throws {
        useSnapshotLanguage
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = MemoryDefaults()
        defaults.set("/usr/local/bin/claude", forKey: ClaudeUsageCommand.pathKey)
        let tabs = try tabs(defaults)
        tabs.select(tab)
        let window = tabs.makeWindow()
        for suffix in ["", "-entier"] {
            if !suffix.isEmpty { window.setContentSize(NSSize(width: 600, height: 1000)) }
            try await settle(window)
            let frame = try #require(window.contentView?.superview)
            let bitmap = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
            frame.cacheDisplay(in: frame.bounds, to: bitmap)
            let name = "\(snapshotLanguage ?? "fr")-\(SettingsTab.allCases.firstIndex(of: tab)! + 1)-\(tab.rawValue)\(suffix).png"
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: outputFolder!).appending(path: name))
        }
    }
}
