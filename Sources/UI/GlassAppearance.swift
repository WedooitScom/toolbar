import AppKit
import SwiftUI

/// Couleur du verre, mémorisée sous la forme « #RRGGBB ».
struct GlassTint: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        (self.red, self.green, self.blue) = (red, green, blue)
    }

    init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double(value >> 16) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    init?(_ color: Color) {
        guard let color = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func clamp(_ value: CGFloat) -> Double { min(max(Double(value), 0), 1) }
        self.init(red: clamp(color.redComponent), green: clamp(color.greenComponent), blue: clamp(color.blueComponent))
    }

    var hex: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    var color: Color { Color(red: red, green: green, blue: blue) }

    struct Preset: Identifiable {
        var name: String
        /// Vide pour le verre neutre.
        var hex: String
        var id: String { name }
    }

    static let presets = [
        Preset(name: String(localized: "Neutre"), hex: ""), Preset(name: String(localized: "Bleu"), hex: "#2F7BFF"), Preset(name: String(localized: "Violet"), hex: "#8A4DFF"),
        Preset(name: String(localized: "Vert"), hex: "#1FA864"), Preset(name: String(localized: "Orange"), hex: "#F0761A"), Preset(name: String(localized: "Rose"), hex: "#F0468A"),
    ]
}

/// Réglages d'apparence choisis par l'utilisateur. Transparence et teinte sont indépendantes.
struct GlassAppearance: Equatable, Sendable {
    static let transparencyKey = "glassTransparency"
    static let tintKey = "glassTint"
    static let defaultTransparency = 0.95
    /// Présence de la teinte : perceptible même en transparence maximale, sans cacher l'arrière-plan.
    static let tintStrength = 0.3

    var transparency = defaultTransparency
    var tint: GlassTint?

    /// Voile sombre, quasi nul par défaut.
    func scrim(increasedContrast: Bool) -> Double {
        let chosen = (1 - min(max(transparency, 0), 1)) * 0.75
        return increasedContrast ? max(chosen, 0.65) : chosen
    }

    /// Une teinte claire peu voilée donne un verre clair, sur lequel le texte doit être sombre.
    /// L'arrière-plan réel est inconnu : l'estimation part d'un gris moyen.
    func needsDarkText(increasedContrast: Bool) -> Bool {
        guard let tint else { return false }
        let light = 1 - scrim(increasedContrast: increasedContrast)
        func linear(_ component: Double) -> Double {
            pow((0.46 * (1 - Self.tintStrength) + component * Self.tintStrength) * light, 2.2)
        }
        return 0.2126 * linear(tint.red) + 0.7152 * linear(tint.green) + 0.0722 * linear(tint.blue) > 0.28
    }
}
