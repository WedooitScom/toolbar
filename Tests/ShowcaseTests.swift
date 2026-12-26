import AppKit
import SwiftUI
import Testing
@testable import ToolbarKit

/// Images de la page GitHub (docs/images), avec des données fictives. Voir scripts/showcase.sh.
/// À lancer seul : le fuseau horaire est changé pour tout le processus de test.
private let outputFolder = ProcessInfo.processInfo.environment["SHOWCASE_DIR"]

/// Il est toujours 10:25 sur les images, quelle que soit l'heure du rendu.
@MainActor
private let useShowcaseClock: Void = {
    let minutes = Int(Date.now.timeIntervalSince1970 / 60) % 1440
    var offset = 10 * 60 + 25 - minutes
    if offset < -720 { offset += 1440 }
    NSTimeZone.default = TimeZone(secondsFromGMT: offset * 60)!
}()

private func date(_ days: Int, _ hour: Int, _ minute: Int) -> Date {
    let day = Calendar.current.date(byAdding: .day, value: days, to: .now)!
    return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
}

// MARK: - Données fictives, aux dates cohérentes

@MainActor
private func showcasePanel() -> PanelState {
    var panel = samplePanel()
    let link = URL(string: "https://calendar.google.com/")
    func event(_ title: String, _ start: Date, minutes: Double = 60, allDay: Bool = false, meeting: String? = nil) -> AgendaEvent {
        AgendaEvent(title: title, start: start, end: start.addingTimeInterval(minutes * 60), isAllDay: allDay, link: link, meeting: meeting.flatMap(URL.init(string:)))
    }
    panel.agenda = .loaded(AgendaSummary(current: event("Point d’équipe", date(0, 10, 0), minutes: 30, meeting: "https://meet.google.com/abc"), upcoming: [
        event("Déjeuner fictif", date(0, 12, 30)), event("Atelier fictif en visio", date(1, 14, 0), meeting: "https://visio.test/1"),
        event("Anniversaire fictif", date(2, 0, 0), allDay: true), event("Cours de piano", date(3, 18, 30)), event("Dentiste", date(7, 9, 15)),
    ], link: link))
    let mails = [("Compte rendu de l’atelier", date(0, 10, 12)), ("Facture fictive", date(0, 8, 47)), ("Photos du week-end fictif", date(-1, 19, 5)),
                 ("Invitation", date(-3, 11, 0)), ("Bienvenue", date(-5, 9, 30))]
    panel.mail = .loaded(MailSummary(unread: 12, messages: mails.enumerated().map { index, mail in
        .init(subject: mail.0, sender: index == 1 ? "Service clientèle fictif" : "Camille Martin", date: mail.1, link: link)
    }, link: link))
    let hours: [(Double, Int)] = [(10, 2), (11, 2), (12, 1), (12, 3), (11, 61), (10, 61)]
    let days: [(Double, Double, Int)] = [(4, 12, 2), (5, 11, 61), (3, 9, 3), (2, 10, 0)]
    panel.weather = WeatherState(place: WeatherPlace(id: 1, name: "Ville fictive", detail: "", latitude: 0, longitude: 0), report: WeatherReport(
        temperature: 10.4, feelsLike: 8.2, condition: .init(code: 2, isDay: true),
        hours: hours.enumerated().map { .init(date: date(0, 10 + $0, 0), temperature: $1.0, condition: .init(code: $1.1, isDay: true)) },
        days: days.enumerated().map { .init(date: date($0, 12, 0), low: $1.0, high: $1.1, condition: .init(code: $1.2)) },
        timeZone: .current, readAt: .now))
    return panel
}

@MainActor
private func showcaseTasks() async -> TasksModel {
    let store = FakeTaskStore()
    store.tasks = [
        TaskItem(id: "1", title: "Rappeler le garage (fictif)", due: date(-3, 12, 0)),
        TaskItem(id: "2", title: "Acheter du café", due: date(0, 18, 0), dueHasTime: true),
        TaskItem(id: "3", title: "Préparer l’atelier fictif", due: date(1, 12, 0)),
        TaskItem(id: "4", title: "Arroser les plantes"),
        TaskItem(id: "5", title: "Envoyer le devis fictif", completed: date(0, 9, 0)),
    ]
    let tasks = TasksModel(local: LocalTaskStore(notes: NotesModel(vault: nil)), reminders: store, defaults: MemoryDefaults(),
                           access: { .granted }, requestAccess: { .denied })
    await tasks.reload()
    return tasks
}

/// Icônes dessinées ici : celles du Finder montreraient les apps installées sur le Mac du rendu.
@MainActor
private func showcaseShelf(in folder: ShelfFolder) -> ShelfStore {
    let files: [(String, Int, NSColor)] = [("Budget fictif.xlsx", 58_000, .systemGreen), ("Photo fictive.jpg", 2_400_000, .systemTeal), ("Rapport fictif.pdf", 245_000, .systemRed)]
    let shelf = ShelfStore(defaults: MemoryDefaults(), storage: nil)
    shelf.add([folder.folder("Projet fictif")])
    for (name, bytes, color) in files {
        let url = folder.file(name, bytes: bytes)
        let icon = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { _ in
            let sheet = NSBezierPath(roundedRect: NSRect(x: 22, y: 6, width: 84, height: 116), xRadius: 10, yRadius: 10)
            NSColor.white.setFill()
            sheet.fill()
            sheet.addClip()
            color.setFill()
            NSRect(x: 22, y: 6, width: 84, height: 38).fill()
            let text = NSAttributedString(string: url.pathExtension.uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 26, weight: .bold), .foregroundColor: NSColor.white])
            text.draw(at: NSPoint(x: 64 - text.size().width / 2, y: 9))
            NSColor(white: 0.8, alpha: 1).setFill()
            for y in [60, 76, 92] { NSRect(x: 36, y: y, width: 56, height: 5).fill() }
            return true
        }
        NSWorkspace.shared.setIcon(icon, forFile: url.path)
        shelf.add([url])
    }
    return shelf
}

// MARK: - Dessin

@MainActor
private func canvas(_ size: CGSize, scale: CGFloat = 2, draw: (CGContext) throws -> Void) throws -> NSBitmapImageRep {
    let blank = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let bitmap = try #require(blank.retagging(with: .sRGB))
    bitmap.size = size
    let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    try draw(context.cgContext)
    return bitmap
}

private func write(_ bitmap: NSBitmapImageRep, _ name: String) throws {
    let url = URL(filePath: outputFolder!).appending(path: name)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
}

private func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

@MainActor
private func text(_ string: String, size: CGFloat, weight: NSFont.Weight = .regular, alpha: CGFloat = 1, at point: CGPoint, centered: Bool = false) {
    let text = NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(white: 1, alpha: alpha)])
    text.draw(at: CGPoint(x: point.x - (centered ? text.size().width / 2 : 0), y: point.y))
}

/// Faux écran : cadre sombre, fond d'écran et barre de menus. Rend la surface utile, dont le bord droit porte la barre.
@MainActor
private func drawScreen(in frame: CGRect) -> CGRect {
    let bezel: CGFloat = 6, screen = frame.insetBy(dx: bezel, dy: bezel)
    NSColor(white: 0.07, alpha: 1).setFill()
    NSBezierPath(roundedRect: frame, xRadius: 16, yRadius: 16).fill()
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSBezierPath(roundedRect: screen, xRadius: 10, yRadius: 10).addClip()
    NSGradient(starting: color(0x3D4E86), ending: color(0x27345F))?.draw(in: screen, angle: -90)
    NSColor(white: 1, alpha: 0.14).setFill()
    CGRect(x: screen.minX, y: screen.maxY - 14, width: screen.width, height: 14).fill()
    return screen
}

// MARK: - Images

struct ShowcasePanel: Sendable {
    var item: TabItem
    var music = ""
    var isReminder = false
}

struct ShowcaseImage: Sendable, CustomTestStringConvertible {
    var name: String
    var top: Int
    var bottom: Int
    var panels: [ShowcasePanel]
    var testDescription: String { name }

    static let all = [
        Self(name: "hero", top: 0x30286E, bottom: 0xD66852, panels: [.init(item: .claude), .init(item: .music, music: "mac"), .init(item: .agenda)]),
        Self(name: "google-meteo", top: 0x1E4678, bottom: 0x5AAABE, panels: [.init(item: .mail), .init(item: .weather)]),
        Self(name: "notes-taches", top: 0x6E3C1E, bottom: 0xDCAA50, panels: [.init(item: .notes), .init(item: .tasks)]),
        Self(name: "presse-papiers-rappel", top: 0x285A46, bottom: 0x82BE82, panels: [.init(item: .clipboard), .init(item: .agenda, isReminder: true)]),
        Self(name: "etagere", top: 0x5A1E3C, bottom: 0xD2788C, panels: [.init(item: .shelf), .init(item: .codex)]),
        Self(name: "kef", top: 0x3C1E5A, bottom: 0x9650A0, panels: [.init(item: .music, music: "kef")]),
    ]
}

/// Fenêtre de rendu : assez haute pour la pile et ses évasements. Le volet ouvert en occupe les 314 derniers points en largeur.
private let panelWindow = CGSize(width: 354, height: 860)
private let panelWidth: CGFloat = 314

/// Un volet ouvert, sur fond transparent, et la partie occupée en hauteur, depuis le bas.
@MainActor
private func panelPicture(_ panel: ShowcasePanel) async throws -> (image: CGImage, bottom: CGFloat, height: CGFloat) {
    let height = panelWindow.height
    let model = TabModel(bar: EdgeBarModel(defaults: MemoryDefaults()))
    model.panel = showcasePanel()
    model.availableHeight = height
    if panel.isReminder {
        let start = date(0, 10, 30)
        let event = AgendaEvent(title: "Revue de projet fictive", start: start, end: start.addingTimeInterval(1800), isAllDay: false, meeting: URL(string: "https://meet.google.com/abc"))
        model.show(MeetingReminder(event: event, key: "fictif", ends: start.addingTimeInterval(300)))
    }
    model.expand()
    model.open(panel.item)
    let music = sampleMusic(panel.music), clipboard = sampleClipboard(), notes = sampleNotes(""), tasks = await showcaseTasks()
    let files = ShelfFolder()
    defer { files.remove() }
    let shelf = showcaseShelf(in: files)
    music.speaker.setVisibility(panel.music == "kef" ? .drawer : .tab)
    defer { music.speaker.setVisibility(.hidden) }
    try await Task.sleep(for: .milliseconds(300))
    // Premier rendu pour mesurer le volet, second directement dans l'état final.
    func render() -> NSWindow {
        window(model, music: music, clipboard: clipboard, shelf: shelf, notes: notes, tasks: tasks, material: .blur, appearance: GlassAppearance(), height: height)
    }
    _ = render()
    try await Task.sleep(for: .milliseconds(50))
    let view = try #require(render().contentView)
    view.layoutSubtreeIfNeeded()
    let bitmap = try canvas(panelWindow) { _ in }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    // Les ombres douces de la languette ne comptent pas comme contenu.
    let filled = (0..<bitmap.pixelsHigh).filter { y in stride(from: 0, to: bitmap.pixelsWide, by: 2).contains { (bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.6 } }
    let (top, bottom) = (try #require(filled.first), try #require(filled.last))
    // Rien de coupé : la languette et ses évasements tiennent dans la fenêtre.
    #expect(top > 0 && bottom < bitmap.pixelsHigh - 1)
    return (try #require(bitmap.cgImage), CGFloat(bitmap.pixelsHigh - 1 - bottom) / 2, CGFloat(bottom - top + 1) / 2)
}

@MainActor
@Test(.enabled(if: outputFolder != nil), arguments: ShowcaseImage.all)
func showcasePanels(image: ShowcaseImage) async throws {
    useShowcaseClock
    var pictures: [(image: CGImage, bottom: CGFloat, height: CGFloat)] = []
    for panel in image.panels { pictures.append(try await panelPicture(panel)) }
    let margin: CGFloat = 45, gap: CGFloat = 35, count = CGFloat(pictures.count)
    let size = CGSize(width: panelWidth * count + gap * (count - 1) + margin * 2, height: pictures.map(\.height).max()! + margin * 2)
    try write(canvas(size) { context in
        NSGradient(starting: color(image.top), ending: color(image.bottom))?.draw(in: CGRect(origin: .zero, size: size), angle: -90)
        context.setShadow(offset: CGSize(width: 0, height: -16), blur: 44, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        for (index, picture) in pictures.enumerated() {
            let right = margin + panelWidth + CGFloat(index) * (panelWidth + gap)
            let origin = CGPoint(x: right - panelWindow.width, y: (size.height - picture.height) / 2 - picture.bottom)
            context.draw(picture.image, in: CGRect(origin: origin, size: panelWindow))
        }
    }, "\(image.name).png")
}

/// Agrandissement de la barre, rendue directement à cette taille : rien n'est étiré.
private let barZoom: CGFloat = 2

@MainActor
private func drawBar(_ picture: CGImage, on screen: CGRect) {
    let size = CGSize(width: barPictureArea.width * barZoom, height: barPictureArea.height * barZoom)
    NSGraphicsContext.current?.cgContext.draw(picture, in: CGRect(origin: CGPoint(x: screen.maxX - size.width, y: screen.midY - size.height / 2), size: size))
}

@MainActor
private func showcaseBar(_ alert: BarCase.Alert, hasDisc: Bool, music: MusicModel) throws -> CGImage {
    try #require(try barPicture(BarCase(alert: alert, hasDisc: hasDisc, backdrop: "aucun"), music: music, scale: Int(barZoom) * 2).retagging(with: .sRGB)?.cgImage)
}

/// Les quatre états de la vague, chacun au bord d'un faux écran.
@MainActor
@Test(.enabled(if: outputFolder != nil))
func showcaseBarStates() async throws {
    let music = sampleMusic("mac")
    try await Task.sleep(for: .milliseconds(300))
    let states: [(BarCase.Alert, Bool, String, String)] = [
        (.normal, false, "At rest", "A thin line of light"), (.normal, true, "Music playing", "The cover spins"),
        (.limite, false, "Claude limit near", "Orange, with the usage"), (.reunion, false, "Meeting soon", "Blue, with the minutes left"),
    ]
    let margin: CGFloat = 45, gap: CGFloat = 28, cell = CGSize(width: 200, height: 372), caption: CGFloat = 58
    let size = CGSize(width: cell.width * 4 + gap * 3 + margin * 2, height: cell.height + caption + margin * 2)
    try write(canvas(size) { _ in
        NSGradient(starting: color(0x14323C), ending: color(0x3C8C82))?.draw(in: CGRect(origin: .zero, size: size), angle: -90)
        for (index, state) in states.enumerated() {
            let frame = CGRect(origin: CGPoint(x: margin + CGFloat(index) * (cell.width + gap), y: margin + caption), size: cell)
            // Seul le bord droit de l'écran est montré : la gauche est coupée net.
            NSGraphicsContext.saveGraphicsState()
            frame.clip()
            drawBar(try showcaseBar(state.0, hasDisc: state.1, music: music), on: drawScreen(in: CGRect(x: frame.minX - 60, y: frame.minY, width: frame.width + 60, height: frame.height)))
            NSGraphicsContext.restoreGraphicsState()
            text(state.2, size: 16, weight: .semibold, at: CGPoint(x: frame.midX, y: margin + 22), centered: true)
            text(state.3, size: 13, alpha: 0.9, at: CGPoint(x: frame.midX, y: margin), centered: true)
        }
    }, "barre.png")
}

/// Images de barre.gif : 12 secondes, soit deux tours de disque, pour boucler sans saut.
@MainActor
@Test(.enabled(if: outputFolder != nil))
func showcaseBarLoop() async throws {
    let music = sampleMusic("mac")
    try await Task.sleep(for: .milliseconds(300))
    let disc = try #require(DiscView.render(try #require(music.active?.cover)))
    let states: [(BarCase.Alert, TabItem?, String, String)] = [
        (.normal, nil, "Music playing", "The cover spins on the edge of the screen"),
        (.limite, .claude, "Claude limit near", "The light turns orange"), (.reunion, .agenda, "Meeting soon", "The light turns blue"),
    ]
    let size = CGSize(width: 640, height: 420), whole = CGRect(origin: .zero, size: size)
    // Décor et barre de chaque état ; seul le disque est redessiné ensuite.
    let scenes = try states.map { state -> CGImage in
        let scene = try canvas(size) { _ in
            NSGradient(starting: color(0x14323C), ending: color(0x3C8C82))?.draw(in: whole, angle: -90)
            let screen = drawScreen(in: whole.insetBy(dx: 28, dy: 24))
            drawBar(try showcaseBar(state.0, hasDisc: true, music: music), on: screen)
            text(state.2, size: 30, weight: .semibold, at: CGPoint(x: screen.minX + 48, y: screen.midY + 2))
            text(state.3, size: 17, alpha: 0.85, at: CGPoint(x: screen.minX + 48, y: screen.midY - 28))
        }
        return try #require(scene.cgImage)
    }
    let screen = whole.insetBy(dx: 34, dy: 30)
    func draw(_ index: Int, angle: CGFloat, in context: CGContext) {
        context.draw(scenes[index], in: whole)
        let center = BarLayout(alertItem: states[index].1, hasDisc: true).discCenter(in: CGSize(width: 354, height: 760))
        let side = BarLayout.discDiameter * barZoom
        context.saveGState()
        context.translateBy(x: screen.maxX - (354 - center.x) * barZoom, y: screen.midY + (380 - center.y) * barZoom)
        context.rotate(by: -angle)
        context.draw(disc, in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
        context.restoreGState()
    }
    let rate = 20, perState = 4 * rate, fade = 7, count = perState * states.count
    for frame in 0..<count {
        let angle = CGFloat(frame) / CGFloat(6 * rate) * 2 * .pi, index = frame / perState
        let progress = CGFloat(max(frame % perState - (perState - fade), 0)) / CGFloat(fade)
        try autoreleasepool {
            try write(canvas(size) { context in
                draw(index, angle: angle, in: context)
                guard progress > 0 else { return }
                context.setAlpha(progress)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                draw((index + 1) % states.count, angle: angle, in: context)
                context.endTransparencyLayer()
            }, "boucle/\(String(format: "%03d", frame)).png")
        }
    }
}
