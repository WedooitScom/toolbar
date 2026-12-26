import AppKit
import SwiftUI
import Testing
@testable import ToolbarKit

private let outputFolder = ProcessInfo.processInfo.environment["PANEL_SNAPSHOT_DIR"]
/// `en` : captures en anglais, avec les textes de l'app compilée (build/Build/Products/Debug). À lancer seul
/// (`-only-testing:ToolbarTests/renderTab(scenario:variant:)`) : le choix vaut pour tout le processus de test.
private let snapshotLanguage = ProcessInfo.processInfo.environment["PANEL_SNAPSHOT_LANGUAGE"]

/// Hors de l'app, `Bundle.main` est l'outil de test : il est remplacé par l'app compilée, et la langue est posée
/// dans le domaine des arguments, en mémoire seulement, comme `-AppleLanguages (en)`. Rien n'est écrit sur le disque.
@MainActor
private let useSnapshotLanguage: Void = {
    guard let snapshotLanguage else { return }
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    guard let app = Bundle(url: root.appending(path: "build/Build/Products/Debug/Toolbar.app")),
          let method = class_getClassMethod(Bundle.self, #selector(getter: Bundle.main)) else { return }
    UserDefaults.standard.setVolatileDomain([AppLanguage.key: [snapshotLanguage]], forName: UserDefaults.argumentDomain)
    let main: @convention(block) (AnyObject) -> Bundle = { _ in app }
    method_setImplementation(method, imp_implementationWithBlock(main))
}()

@MainActor
func samplePanel() -> PanelState {
    let now = Date.now
    var panel = PanelState()
    panel.usage = UsageSnapshot(reports: [.today: UsageReport(models: [
        ModelUsage(name: "Sonnet 5.5", counts: .init(input: 48_200, output: 312_400, cacheCreation: 2_140_000, cacheRead: 61_300_000)),
        ModelUsage(name: "Opus 5.5", counts: .init(input: 9_150, output: 92_800, cacheCreation: 310_000, cacheRead: 4_020_000)),
        ModelUsage(name: "Haiku 4.5", counts: .init(input: 4_000, output: 27_000)),
        ModelUsage(name: "Fable 5", counts: .init(input: 100, output: 2_000)),
    ])], fileCount: 2)
    panel.limits = LimitsState(limits: SubscriptionLimits(
        session: .init(used: 49, resetsAt: now.addingTimeInterval(13_600)),
        week: .init(used: 74, resetsAt: now.addingTimeInterval(176_000)),
        models: [.init(name: "Fable", window: .init(used: 93, resetsAt: now.addingTimeInterval(176_000)))], readAt: now), isLoading: false)
    panel.codex = CodexSnapshot(hasFolder: true, limits: CodexLimits(windows: [
        .init(used: 37, minutes: 300, resetsAt: now.addingTimeInterval(9_000)),
        .init(used: 12, minutes: 10080, resetsAt: now.addingTimeInterval(400_000)),
    ], plan: "plus", readAt: now.addingTimeInterval(-7_300)), usage: UsageSnapshot(reports: [.today: UsageReport(models: [
        ModelUsage(name: "gpt-exemple-6", counts: .init(input: 820_000, output: 96_000, cacheRead: 7_400_000)),
        ModelUsage(name: "codex-auto-review", counts: .init(input: 41_000, output: 6_200, cacheRead: 380_000)),
    ])], fileCount: 3), lastActivity: now.addingTimeInterval(-7_300))
    let today = Calendar.current.startOfDay(for: now)
    panel.weather = WeatherState(place: WeatherPlace(id: 1, name: "Ville fictive", detail: "", latitude: 0, longitude: 0), report: WeatherReport(
        temperature: 10.4, feelsLike: 6.7, condition: .init(code: 2, isDay: false),
        hours: (0..<6).map { .init(date: now.addingTimeInterval(Double($0) * 3600), temperature: 10 - Double($0) * 2.4, condition: .init(code: [2, 3, 61, 80, 71, 0][$0], isDay: false)) },
        days: (0..<4).map { .init(date: today.addingTimeInterval(Double($0) * 90_000), low: Double(-$0), high: 12 - Double($0), condition: .init(code: [2, 61, 95, 0][$0])) },
        timeZone: .current, readAt: now))
    let link = URL(string: "https://mail.google.com/mail/")
    let subjects = ["Exemple d’objet de message assez long pour être tronqué", "Facture fictive", "", "Compte rendu", "Invitation"]
    panel.mail = .loaded(MailSummary(unread: 12, messages: subjects.enumerated().map { index, subject in
        .init(subject: subject, sender: index == 1 ? "Service clientèle d’une société au nom interminable" : "Camille Martin",
              date: now.addingTimeInterval(-Double(index * index) * 20_000), link: link)
    }, link: link))
    func event(_ title: String, _ hours: Double, allDay: Bool = false, meeting: String? = nil) -> AgendaEvent {
        AgendaEvent(title: title, start: now.addingTimeInterval(hours * 3600), end: now.addingTimeInterval(hours * 3600 + 1800), isAllDay: allDay,
                    link: link, meeting: meeting.flatMap(URL.init(string:)))
    }
    panel.agenda = .loaded(AgendaSummary(current: event("Point d’équipe", 0, meeting: "https://meet.google.com/abc"), upcoming: [
        event("Déjeuner fictif", 24), event("Réunion au titre vraiment très long pour le volet", 26, meeting: "https://sous-domaine-tres-long.entreprise.visio.test/1"),
        event("Férié", 48, allDay: true), event("", 72), event("Dentiste", 200),
    ], link: link))
    return panel
}

@MainActor
private final class SilentPlayer: StreamPlayer {
    var state = PlayerState.stopped { didSet { onChange() } }
    var volume = 40
    var onChange: () -> Void = {}
    var onText: (String) -> Void = { _ in }
    func play(_ stream: URL) { state = .playing }
    func stop() { state = .stopped }
}

/// Musique fictive : aucune requête ne sort du test, aucun son, aucun visage réel.
@MainActor
func sampleMusic(_ scenario: String = "") -> MusicModel {
    let speaker = SpeakerModel {
        KefClient(host: "enceinte.test", send: FakeSpeaker.send(
            source: scenario == "kef-veille" ? "standby" : scenario == "kef-tv" ? "tv" : "wifi",
            failure: scenario == "kef-injoignable" ? URLError(.timedOut) : scenario == "kef-refus" ? FakeSpeaker.denied : nil))
    }
    let defaults = MemoryDefaults()
    let drawing = NSImage(size: NSSize(width: 250, height: 250), flipped: false) { rect in
        NSGradient(starting: .systemOrange, ending: .systemPurple)?.draw(in: rect, angle: 60)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: 85, y: 110, width: 80, height: 90)).fill()
        NSBezierPath(ovalIn: NSRect(x: 45, y: -70, width: 160, height: 160)).fill()
        return true
    }
    let photo = NSBitmapImageRep(data: drawing.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    let sleeve = NSImage(size: NSSize(width: 250, height: 250), flipped: false) { rect in
        NSGradient(starting: .systemYellow, ending: .systemRed)?.draw(in: rect, angle: 45)
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 250, height: 90)).fill()
        return true
    }
    let cover = NSBitmapImageRep(data: sleeve.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    let start = Int(Date.now.timeIntervalSince1970) - 30
    let music = MusicModel(favorites: RadioFavorites(defaults: defaults), speaker: speaker, player: SilentPlayer(),
                           lastfm: LastFMTests.model(credentials: nil), defaults: defaults) { request in
        let body = switch request.url!.host() {
        case "core-search.radioplayer.cloud" where scenario != "mac-sans-titre":
            Data(#"{"results":{"previous":[],"now":{"song":true,"artistName":"Les Exemples","name":"Chanson fictive","startTime":"\#(start)","stopTime":"\#(start + 245)"}}}"#.utf8)
        case "api.deezer.com" where request.url!.path() == "/search/track" && scenario != "mac-initiales":
            Data(#"{"data":[{"title":"Chanson fictive","duration":245,"artist":{"name":"Les Exemples","picture_medium":"https://cdn-images.dzcdn.net/a/b.jpg"},"album":{"title":"Album fictif","cover_medium":"https://cdn-images.dzcdn.net/pochette.jpg"}}]}"#.utf8)
        case "itunes.apple.com" where scenario != "mac-initiales":
            Data(#"{"results":[{"artistName":"Les Exemples","trackName":"Chanson fictive","releaseDate":"1986-01-01"}]}"#.utf8)
        case "cdn-images.dzcdn.net": request.url!.path() == "/pochette.jpg" ? cover : photo
        default: Data("{}".utf8)
        }
        return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    music.isExclusive = false
    if scenario.hasPrefix("kef") { music.output = .kef }
    if scenario.hasPrefix("mac"), scenario != "mac-arret" { music.play(music.favorites.stations[0]) }
    return music
}

/// SwiftUI rend certains textes à la définition de l'écran : une capture agrandie demande la sienne.
private final class ScaledWindow: NSWindow {
    private let scale: CGFloat
    override var backingScaleFactor: CGFloat { scale }

    init(scale: CGFloat) {
        self.scale = scale
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
    }
}

@MainActor
func window(_ model: TabModel, music: MusicModel = sampleMusic(), clipboard: ClipboardStore? = nil, shelf: ShelfStore? = nil, notes: NotesModel? = nil, tasks: TasksModel? = nil, backdrop: String? = nil,
            material: SurfaceMaterial? = nil, appearance: GlassAppearance? = nil, height: CGFloat = 760, scale: CGFloat = 2) -> NSWindow {
    let root = ZStack {
        switch backdrop {
        case "clair": Color.white
        case "sombre": Color(white: 0.05)
        case "noir": Color.black
        case "gris": Color(white: 0.5)
        case "couleur": LinearGradient(colors: [.teal, .orange, .indigo], startPoint: .top, endPoint: .bottom)
        case "charge":
            LinearGradient(colors: [.teal, .orange, .indigo, .mint], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(String(repeating: "Fenêtre chargée de texte. ", count: 130)).font(.system(size: 13)).foregroundStyle(.black)
        default: Color.clear
        }
        TabView(model: model, music: music, actions: PanelActions(), clipboard: clipboard, shelf: shelf, notes: notes, tasks: tasks, material: material, appearance: appearance)
    }
    _ = NSApplication.shared
    let window = scale == 2 ? EdgePanel() : ScaledWindow(scale: scale)
    let view = EdgeHostingView(rootView: root)
    view.sizingOptions = []
    window.contentView = view
    window.setFrame(CGRect(x: 0, y: 0, width: 354, height: height), display: false)
    view.layoutSubtreeIfNeeded()
    return window
}

/// Copies fictives, jamais lues dans le vrai presse-papiers.
@MainActor
func sampleClipboard() -> ClipboardStore {
    let store = ClipboardStore(defaults: MemoryDefaults(), storage: nil)
    let drawing = NSImage(size: NSSize(width: 160, height: 100), flipped: false) { rect in
        NSGradient(starting: .systemTeal, ending: .systemIndigo)?.draw(in: rect, angle: 30)
        return true
    }
    let image = NSBitmapImageRep(data: drawing.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    let now = Date.now
    store.add(.text("Note épinglée : numéro de commande fictif 0000-1234"), source: "Notes", now: now.addingTimeInterval(-90_000))
    store.togglePin(store.items[0].id)
    store.add(.files([URL(filePath: "/Users/exemple/Documents/Rapport fictif.pdf"), URL(filePath: "/Users/exemple/Documents/Annexe.key")]),
              source: "Finder", now: now.addingTimeInterval(-7200))
    store.add(.image(data: image, type: NSPasteboard.PasteboardType.png.rawValue, thumbnail: ClipboardFilter.thumbnail(image)),
              source: "Aperçu", now: now.addingTimeInterval(-1800))
    store.add(.text("func exemple() {\n    print(\"Bonjour\")\n}"), source: "Xcode", now: now.addingTimeInterval(-600))
    store.add(.text("Un paragraphe fictif assez long pour montrer que le texte est tronqué après deux lignes dans le volet du presse-papiers."),
              source: "Safari", now: now.addingTimeInterval(-60))
    return store
}

/// Étagère fictive : des fichiers créés dans un dossier temporaire, dont un supprimé aussitôt (introuvable).
@MainActor
private func sampleShelf(_ scenario: String, in folder: ShelfFolder) -> ShelfStore {
    let shelf = ShelfStore(defaults: MemoryDefaults(), storage: nil)
    guard scenario != "etagere-vide" else { return shelf }
    let gone = folder.file("Ancien devis fictif.pdf")
    shelf.add([gone])
    try? FileManager.default.removeItem(at: gone)
    shelf.add([folder.folder("Projet fictif"), folder.file("Photo de vacances fictive.jpg", bytes: 2_400_000)])
    shelf.add([folder.file("Rapport fictif au nom assez long pour être tronqué.pdf", bytes: 245_000)])
    return shelf
}

/// Notes fictives. « illisibles » : fichier abîmé dans un dossier temporaire, clé simulée.
@MainActor
func sampleNotes(_ scenario: String) -> NotesModel {
    if scenario == "notes-illisibles" {
        let folder = FileManager.default.temporaryDirectory.appending(path: "toolbar-snapshot-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data("abîmé".utf8).write(to: folder.appending(path: "notes.sealed"))
        let keys = MemoryKeyStore()
        keys.key = .init(size: .bits256)
        defer { try? FileManager.default.removeItem(at: folder) }
        return NotesModel(vault: NotesVault(folder: folder, keys: keys))
    }
    let notes = NotesModel(vault: nil)
    notes.setText("Courses fictives\n- pain\n- café « moulu »\n\nIdentifiant de démonstration : demo@example.test")
    notes.create()
    notes.setText("Commande fictive 0000-1234")
    notes.create()
    notes.create()
    notes.setText("Brouillon : réponse à envoyer demain -- vérifier les \"guillemets droits\".")
    notes.select(index: 0)
    return notes
}

/// Tâches fictives, d'un faux magasin Rappels : aucune demande d'accès.
@MainActor
private func sampleTasks(_ scenario: String) async -> TasksModel {
    let store = FakeTaskStore()
    let now = Date.now
    store.tasks = [
        TaskItem(id: "1", title: "Rappeler le garage (fictif)", due: now.addingTimeInterval(-3 * 86_400)),
        TaskItem(id: "2", title: "Acheter du café", due: Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: now), dueHasTime: true),
        TaskItem(id: "3", title: "Préparer la réunion de lundi", due: now.addingTimeInterval(86_400 * 2)),
        TaskItem(id: "4", title: "Arroser les plantes"),
        TaskItem(id: "5", title: "Envoyer le devis fictif", completed: now.addingTimeInterval(-3600)),
    ]
    let tasks = TasksModel(local: LocalTaskStore(notes: NotesModel(vault: nil)), reminders: store, defaults: MemoryDefaults(),
                           access: { scenario == "taches-activer" ? .notDetermined : .granted }, requestAccess: { .denied })
    await tasks.reload()
    return tasks
}

/// Rend la languette en PNG avec des données fictives. Voir README, « Tests ».
/// Le verre natif est composé par le serveur de fenêtres et ne peut pas être capturé ici : ces images
/// utilisent la matière de repli, sans son flou. Elles valident le contenu et les contrastes, pas le verre.
@MainActor
@Test(.enabled(if: outputFolder != nil),
      arguments: ["replie", "languette", "claude", "claude-indisponible", "chatgpt", "chatgpt-reinitialise", "chatgpt-absent", "gmail", "gmail-lu", "gmail-expire", "calendrier",
                  "meteo", "meteo-sans-ville", "presse-papiers", "presse-papiers-vide", "presse-papiers-plein", "etagere", "etagere-vide", "notes", "notes-illisibles", "taches", "taches-activer", "rappel", "rappel-sans-visio", "mac", "mac-arret", "mac-initiales", "mac-sans-titre", "kef", "kef-tv", "kef-veille", "kef-injoignable", "kef-refus"],
      ["clair", "sombre", "charge", "opaque", "contraste", "bleu", "jaune"])
func renderTab(scenario: String, variant: String) async throws {
    useSnapshotLanguage
    let model = TabModel()
    model.panel = samplePanel()
    // Hauteur de la fenêtre de rendu.
    model.availableHeight = 760
    if scenario == "gmail-expire" { model.panel.mail = .expired }
    if scenario == "gmail-lu" {
        model.panel.mail = .loaded(MailSummary(unread: 0, latest: .init(subject: "Déjà lu", sender: "Camille Martin", date: .now)))
    }
    if scenario.hasPrefix("rappel") {
        guard case .loaded(let agenda) = model.panel.agenda, var event = agenda.upcoming.first else { return }
        event.title = "Revue de projet fictive"
        event.start = Date.now.addingTimeInterval(299)
        event.end = event.start.addingTimeInterval(1800)
        event.meeting = scenario == "rappel" ? URL(string: "https://meet.google.com/abc-defg-hij") : nil
        model.show(MeetingReminder(event: event, key: "fictif", ends: event.start.addingTimeInterval(300)))
    }
    if scenario != "replie" { model.expand() }
    if scenario == "claude-indisponible" { model.panel.limits = LimitsState(failure: LimitsError.timedOut.message, isLoading: false) }
    if scenario == "chatgpt-absent" { model.panel.codex = CodexSnapshot() }
    if scenario == "chatgpt-reinitialise", var limits = model.panel.codex?.limits {
        // Relevé de la veille : la fenêtre de 5 heures est passée, son pourcentage n'est plus montré.
        limits.readAt = .now.addingTimeInterval(-86_400)
        limits.windows[0].resetsAt = .now.addingTimeInterval(-60_000)
        model.panel.codex?.limits = limits
        model.panel.codex?.lastActivity = limits.readAt
    }
    let item: TabItem? = switch scenario {
    case "claude", "claude-indisponible": .claude
    case "chatgpt", "chatgpt-reinitialise", "chatgpt-absent": .codex
    case "gmail", "gmail-lu", "gmail-expire": .mail
    case "calendrier", "rappel", "rappel-sans-visio": .agenda
    case "presse-papiers", "presse-papiers-vide", "presse-papiers-plein": .clipboard
    case "etagere", "etagere-vide": .shelf
    case "notes", "notes-illisibles": .notes
    case "taches", "taches-activer": .tasks
    case "meteo", "meteo-sans-ville": .weather
    case let name where name.hasPrefix("kef") || name.hasPrefix("mac"): .music
    default: nil
    }
    if let item { model.open(item) }
    if scenario == "meteo-sans-ville" { model.panel.weather = WeatherState() }
    let music = sampleMusic(scenario)
    let clipboard = scenario == "presse-papiers-vide" ? ClipboardStore(defaults: MemoryDefaults(), storage: nil) : sampleClipboard()
    if scenario == "presse-papiers-plein" {
        for index in 1...15 { clipboard.add(.text("Copie fictive numéro \(index)"), source: "TextEdit", now: .now.addingTimeInterval(-Double(index))) }
    }
    music.speaker.setVisibility(scenario.hasPrefix("kef") ? .drawer : .tab)
    defer { music.speaker.setVisibility(.hidden) }
    try await Task.sleep(for: .milliseconds(200))

    // Premier rendu pour mesurer le volet, second directement dans l'état final.
    let notes = sampleNotes(scenario)
    let tasks = await sampleTasks(scenario)
    let files = ShelfFolder()
    defer { files.remove() }
    let shelf = sampleShelf(scenario, in: files)
    _ = window(model, music: music, clipboard: clipboard, shelf: shelf, notes: notes, tasks: tasks)
    try await Task.sleep(for: .milliseconds(50))
    let tint: GlassTint? = switch variant {
    case "bleu": GlassTint(hex: "#2F7BFF")
    case "jaune": GlassTint(hex: "#FFF0A0")
    default: nil
    }
    let window = window(model, music: music, clipboard: clipboard, shelf: shelf, notes: notes, tasks: tasks, backdrop: ["clair", "sombre", "charge"].contains(variant) ? variant : "clair",
                        material: variant == "opaque" ? .opaque : .blur, appearance: GlassAppearance(tint: tint))
    if variant == "contraste" { window.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua) }
    let view = try #require(window.contentView)
    view.layoutSubtreeIfNeeded()
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: URL(filePath: outputFolder!).appending(path: "verre-absent-\(variant)-\(scenario)\(snapshotLanguage.map { "-\($0)" } ?? "").png"))
}

/// Un état de la languette repliée. `limit` à 100 : le nombre le plus large.
struct BarCase: Sendable, CustomTestStringConvertible {
    enum Alert: String, CaseIterable, Sendable { case normal, limite, reunion, cent }
    var shape = BarShape.wave
    var size = BarSize.medium
    var glow = BarGlow.normal
    var alert = Alert.normal
    var hasDisc = false
    var backdrop = "clair"

    var testDescription: String {
        let names: [BarShape: String] = [.wave: "vague", .tab: "languette", .line: "trait"], sizes: [BarSize: String] = [.small: "petite", .medium: "moyenne", .large: "grande"]
        let glows: [BarGlow: String] = [.discreet: "discret", .normal: "normal", .vivid: "vif"]
        return [names[shape]!, sizes[size]!, alert == .normal ? "repos-\(glows[glow]!)" : alert.rawValue, hasDisc ? "disque" : "sans-disque", backdrop].joined(separator: "-")
    }

    static let all: [Self] = {
        let alerts: [Alert] = [.normal, .limite, .reunion]
        var cases: [Self] = []
        for backdrop in ["clair", "sombre"] {
            for shape in BarShape.allCases { for hasDisc in [false, true] { for alert in alerts { cases.append(Self(shape: shape, alert: alert, hasDisc: hasDisc, backdrop: backdrop)) } } }
        }
        for size in [BarSize.small, .large] { for hasDisc in [false, true] { for alert in alerts { cases.append(Self(size: size, alert: alert, hasDisc: hasDisc)) } } }
        for shape in [BarShape.wave, .tab] { for hasDisc in [false, true] { cases.append(Self(shape: shape, alert: .cent, hasDisc: hasDisc)) } }
        return cases
    }()
}

/// Zone rendue par `barPicture`, dans la fenêtre de 354 × 760.
let barPictureArea = CGRect(x: 354 - 90, y: 380 - 130, width: 90, height: 260)

/// Bord droit de la fenêtre de rendu. Un `backdrop` inconnu laisse le fond transparent.
@MainActor
func barPicture(_ bar: BarCase, music: MusicModel, scale: Int = 3) throws -> NSBitmapImageRep {
    let defaults = MemoryDefaults()
    defaults.set(bar.shape.rawValue, forKey: BarSettings.shapeKey)
    defaults.set(bar.size.rawValue, forKey: BarSettings.sizeKey)
    defaults.set(bar.glow.rawValue, forKey: BarSettings.glowKey)
    let now = Date.now
    let model = TabModel(bar: EdgeBarModel(defaults: defaults) { now })
    model.bar.isMusicPlaying = { bar.hasDisc }
    if bar.alert == .limite || bar.alert == .cent {
        model.bar.update(limits: SubscriptionLimits(session: .init(used: bar.alert == .cent ? 100 : 82, resetsAt: now.addingTimeInterval(3600)), readAt: now))
    }
    if bar.alert == .reunion {
        model.bar.update(events: [AgendaEvent(title: "Point fictif", start: now.addingTimeInterval(700), end: now.addingTimeInterval(2500), isAllDay: false, id: "a")])
    }
    let window = window(model, music: music, backdrop: bar.backdrop, material: .blur, appearance: GlassAppearance(), scale: CGFloat(scale))
    let view = try #require(window.contentView)
    let area = barPictureArea
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(area.width) * scale, pixelsHigh: Int(area.height) * scale, bitsPerSample: 8,
                                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.size = area.size
    view.cacheDisplay(in: area, to: bitmap)
    model.bar.stop()
    return bitmap
}

@MainActor
@Test(.enabled(if: outputFolder != nil), arguments: BarCase.all)
func renderBar(bar: BarCase) async throws {
    let music = sampleMusic("mac")
    try await Task.sleep(for: .milliseconds(200))
    let png = try #require(try barPicture(bar, music: music).representation(using: .png, properties: [:]))
    try png.write(to: URL(filePath: outputFolder!).appending(path: "bord-\(bar.testDescription).png"))
}

/// Toutes les captures de la barre sur une planche.
@MainActor
@Test(.enabled(if: outputFolder != nil))
func renderBarSheet() async throws {
    let music = sampleMusic("mac")
    try await Task.sleep(for: .milliseconds(200))
    let columns = 12, cell = CGSize(width: 100, height: 290)
    let rows = (BarCase.all.count + columns - 1) / columns
    let size = CGSize(width: cell.width * CGFloat(columns), height: cell.height * CGFloat(rows))
    let sheet = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8,
                                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    sheet.size = size
    let pictures = try BarCase.all.map { try barPicture($0, music: music) }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
    NSColor(white: 0.55, alpha: 1).setFill()
    CGRect(origin: .zero, size: size).fill()
    for (index, bar) in BarCase.all.enumerated() {
        let origin = CGPoint(x: CGFloat(index % columns) * cell.width + 5, y: size.height - CGFloat(index / columns + 1) * cell.height + 5)
        pictures[index].draw(in: CGRect(origin: origin, size: pictures[index].size))
        let label = bar.testDescription.replacingOccurrences(of: "-\(bar.backdrop)", with: "").replacingOccurrences(of: "sans-disque", with: "sans")
        (label as NSString).draw(in: CGRect(x: origin.x, y: origin.y + 261, width: 92, height: 22),
                                 withAttributes: [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor.black])
    }
    let png = try #require(sheet.representation(using: .png, properties: [:]))
    try png.write(to: URL(filePath: outputFolder!).appending(path: "bord-planche.png"))
}

/// Les trois éclats au repos et l'alerte, à taille réelle : une planche par échelle, sans puis avec disque.
@MainActor
@Test(.enabled(if: outputFolder != nil), arguments: [1, 2], [false, true])
func renderGlowSheet(scale: Int, hasDisc: Bool) async throws {
    let music = sampleMusic("mac")
    try await Task.sleep(for: .milliseconds(200))
    let rows = [BarSize.large, .medium].flatMap { size in
        BarGlow.allCases.map { BarCase(size: size, glow: $0, hasDisc: hasDisc) } + [BarCase(size: size, alert: .limite, hasDisc: hasDisc)]
    }
    let columns = ["noir", "clair", "gris", "couleur"].flatMap { backdrop in BarShape.allCases.map { (backdrop, $0) } }
    let area = barPictureArea.size, size = CGSize(width: area.width * CGFloat(columns.count), height: area.height * CGFloat(rows.count))
    let sheet = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    sheet.size = size
    let folder = URL(filePath: outputFolder!), suffix = "@\(scale)x.png"
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
    for (row, base) in rows.enumerated() {
        for (column, (backdrop, shape)) in columns.enumerated() {
            var bar = base
            (bar.backdrop, bar.shape) = (backdrop, shape)
            let picture = try barPicture(bar, music: music, scale: scale)
            picture.draw(in: CGRect(origin: CGPoint(x: CGFloat(column) * area.width, y: size.height - CGFloat(row + 1) * area.height), size: area))
            try #require(picture.representation(using: .png, properties: [:])).write(to: folder.appending(path: "eclat-\(bar.testDescription)\(suffix)"))
        }
    }
    try #require(sheet.representation(using: .png, properties: [:])).write(to: folder.appending(path: "planche-\(hasDisc ? "disque" : "sans-disque")\(suffix)"))
}

/// Badge de la barre de menus, agrandi trois fois.
@MainActor
@Test(.enabled(if: outputFolder != nil), arguments: ["mac", "mac-sans-titre", "mac-arret"])
func renderBadge(scenario: String) async throws {
    useSnapshotLanguage
    let music = sampleMusic(scenario)
    try await Task.sleep(for: .milliseconds(200))
    let renderer = ImageRenderer(content: MenuBarLabel(limits: samplePanel().limits.limits, music: music)
        .foregroundStyle(.black).padding(4).background(.white))
    renderer.scale = 3
    let image = try #require(renderer.cgImage)
    let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    try png.write(to: URL(filePath: outputFolder!).appending(path: "barre-\(scenario)\(snapshotLanguage.map { "-\($0)" } ?? "").png"))
}

/// Un clic sur une jauge agit alors que le panneau n'est jamais la fenêtre active.
@MainActor
@Test func clickOpensGaugeWithoutFocus() async throws {
    let model = TabModel()
    model.panel = samplePanel()
    model.expand()
    let panel = window(model)
    // Invisible mais réellement affichée, sans quoi SwiftUI ne traite pas les clics.
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    defer { panel.orderOut(nil) }
    try await Task.sleep(for: .milliseconds(100))
    let cell = model.layout.cellFrame(3, in: panel.frame.size)
    let location = CGPoint(x: cell.midX, y: panel.frame.height - cell.midY)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        panel.sendEvent(try #require(NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
    }
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.openItem == .mail)
    #expect(!panel.isKeyWindow)
}

/// Le survol et le clic d'une ligne marchent sans focus, et le clic n'ouvre que le lien de cette ligne.
@MainActor
@Test func mailRowHoversAndOpensWithoutFocus() async throws {
    let model = TabModel()
    model.panel = samplePanel()
    let target = URL(string: "https://mail.google.com/mail/?authuser=a%40example.com#all/a1")!
    model.panel.mail = .loaded(MailSummary(unread: 1, messages: [.init(subject: "Objet", sender: "Camille", date: .now, link: target)]))
    model.expand()
    model.open(.mail)
    var opened: [URL] = []
    let panel = EdgePanel()
    let view = EdgeHostingView(rootView: TabView(model: model, music: sampleMusic(), actions: PanelActions(openLink: { opened.append($0) }), material: .opaque))
    view.sizingOptions = []
    panel.contentView = view
    panel.setFrame(CGRect(x: 0, y: 0, width: 354, height: 760), display: false)
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    defer { panel.orderOut(nil) }
    try await Task.sleep(for: .milliseconds(700))
    func picture() throws -> NSBitmapImageRep {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }
    func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    let outline = model.outline.tab
    // La seule ligne est en bas du volet.
    let bottom = 380 + outline.drawerOffset + outline.drawerHeight / 2
    let row = CGPoint(x: 354 - Theme.tabWidth - Theme.drawerWidth / 2, y: 760 - (bottom - 32))
    let before = try picture()
    func hoverAreas(_ view: NSView) -> [LinkHoverView] { view.subviews.flatMap { [$0 as? LinkHoverView].compactMap(\.self) + hoverAreas($0) } }
    let area = try #require(hoverAreas(view).first { $0.convert($0.bounds, to: nil).contains(row) })
    #expect(area.trackingAreas.contains { $0.options.contains(.activeAlways) })
    area.mouseEntered(with: try event(.mouseMoved, row))
    try await Task.sleep(for: .milliseconds(200))
    let hovered = try picture()
    // Un point vide de la ligne, entre l'expéditeur et l'heure.
    func brightness(_ bitmap: NSBitmapImageRep) -> CGFloat {
        let scale = CGFloat(bitmap.pixelsWide) / 354
        return bitmap.colorAt(x: Int(row.x * scale), y: Int((760 - row.y) * scale))?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0
    }
    #expect(brightness(hovered) > brightness(before) + 0.1)
    if let outputFolder { try #require(hovered.representation(using: .png, properties: [:])).write(to: URL(filePath: outputFolder).appending(path: "survol-gmail.png")) }
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { panel.sendEvent(try event(type, row)) }
    try await Task.sleep(for: .milliseconds(100))
    #expect(opened == [target])
    #expect(!panel.isKeyWindow)
}

/// Fichiers amenés sur la bande de dépôt : la languette s'ouvre sur l'Étagère, le dépôt y range les fichiers.
@MainActor
@Test func dropZoneOpensShelfAndKeepsFiles() async throws {
    let files = ShelfFolder()
    defer { files.remove() }
    let model = TabModel()
    let shelf = ShelfStore(defaults: MemoryDefaults(), storage: nil)
    let controller = TabController(model: model, music: sampleMusic(), shelf: shelf, actions: PanelActions())
    let zone = try #require(controller.dropZoneWindow.contentView as? DropZoneView)
    // Le test ne tient pas de vrai bouton de souris.
    controller.isMouseButtonDown = { true }
    // Hors glisser, la bande n'est pas à l'écran.
    #expect(!controller.dropZoneWindow.isVisible)
    let info = FakeDraggingInfo(urls: [files.file("a.txt"), files.file("b.txt")])
    defer { info.discard() }
    #expect(zone.draggingEntered(info) == .copy)
    #expect(model.isExpanded && model.openItem == .shelf && model.isDragging)
    #expect(zone.performDragOperation(info))
    zone.draggingEnded(info)
    #expect(!model.isDragging)
    #expect(shelf.items.map(\.name) == ["a.txt", "b.txt"])
    #expect(FileManager.default.fileExists(atPath: files.root.appending(path: "a.txt").path))
}

/// ⌘-clic sur deux lignes, sans focus : le glisser emporte les deux ; une ligne hors sélection part seule.
@MainActor
@Test func shelfRowsSelectAndDragWithoutFocus() async throws {
    let files = ShelfFolder()
    defer { files.remove() }
    let model = TabModel()
    model.panel = samplePanel()
    let shelf = ShelfStore(defaults: MemoryDefaults(), storage: nil)
    shelf.add([files.file("a.txt"), files.file("b.txt"), files.file("c.txt")])
    model.expand()
    model.open(.shelf)
    let panel = window(model, shelf: shelf)
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    defer { panel.orderOut(nil) }
    try await Task.sleep(for: .milliseconds(300))
    func rows(_ view: NSView) -> [ShelfDragView] { view.subviews.flatMap { [$0 as? ShelfDragView].compactMap(\.self) + rows($0) } }
    let views = rows(try #require(panel.contentView)).sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
    try #require(views.count == 3)
    func click(_ view: NSView, _ flags: NSEvent.ModifierFlags) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil),
                                                        modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }
    try click(views[0], [])
    try click(views[2], .command)
    try await Task.sleep(for: .milliseconds(50))
    #expect(views[2].handler.dragItems().map(\.url.lastPathComponent) == ["a.txt", "c.txt"])
    #expect(views[1].handler.dragItems().map(\.url.lastPathComponent) == ["b.txt"])
    // Déposé dans une autre app, avec « retirer après » : seul l'élément emporté quitte l'étagère.
    shelf.removesAfterDrop = true
    views[1].handler.dragBegan()
    #expect(model.isDragging)
    views[1].handler.dragEnded([shelf.items[1].id], .copy)
    #expect(!model.isDragging)
    #expect(shelf.items.map(\.name) == ["a.txt", "c.txt"])
    #expect(!panel.isKeyWindow)
}
