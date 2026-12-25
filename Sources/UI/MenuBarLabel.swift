import SwiftUI

/// Une image et un texte : la barre de menus n'affiche rien de plus riche.
struct MenuBarLabel: View {
    let limits: SubscriptionLimits?
    let music: MusicModel

    var body: some View {
        let listening = music.showsBadge ? music.active : nil
        let badge = listening.flatMap(Self.badge)
        HStack {
            if badge != nil, let image = listening?.image {
                Image(nsImage: Self.roundImage(image))
            } else {
                Image(systemName: badge == nil ? "gauge.with.dots.needle.50percent" : "music.note")
            }
            let text = [badge, limitsText].compactMap(\.self).joined(separator: "  |  ")
            if !text.isEmpty { Text(text) }
        }
        .accessibilityLabel([badge, limits.map { String(localized: "Claude, limite 5 heures : \(percent($0.session)), 7 jours : \(percent($0.week))") }]
            .compactMap(\.self).joined(separator: ", "))
    }

    private var limitsText: String? {
        guard let limits, !limits.isEmpty else { return nil }
        return String(localized: "5 h \(percent(limits.session)) | 7 j \(percent(limits.week))")
    }

    /// « Artiste – Titre » raccourci, ou nom de la radio.
    static func badge(_ listening: Listening) -> String? {
        let text = if let artist = listening.artist, let title = listening.title { "\(artist) – \(title)" } else { listening.station }
        guard let text, text.count > 30 else { return text }
        return text.prefix(29).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// La barre de menus ignore les masques SwiftUI : l'image est découpée avant.
    static func roundImage(_ image: NSImage, diameter: CGFloat = 18) -> NSImage {
        NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            NSBezierPath(ovalIn: rect).addClip()
            let side = min(image.size.width, image.size.height)
            let source = NSRect(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2, width: side, height: side)
            NSGraphicsContext.current?.imageInterpolation = .high
            image.draw(in: rect, from: source, operation: .sourceOver, fraction: 1)
            return true
        }
    }

    private func percent(_ window: SubscriptionLimits.Window?) -> String {
        Format.percent(window.map { $0.used / 100 })
    }
}
