import SwiftUI

/// Toutes les constantes visuelles de la languette.
enum Theme {
    // Dimensions
    /// Bande de dépôt au bord de l'écran, pendant un glisser de fichiers : plus large que celle du survol.
    static let dropZoneWidth: CGFloat = 14
    static let tabWidth: CGFloat = 66
    static let tabPadding: CGFloat = 14
    static let cellHeight: CGFloat = 66
    static let gearHeight: CGFloat = 44
    static let separatorHeight: CGFloat = 13
    static let ringDiameter: CGFloat = 42
    static let ringWidth: CGFloat = 3
    static let discDiameter: CGFloat = 33
    static let drawerWidth: CGFloat = 248
    static let drawerPadding = EdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 10)

    // Contour
    static let cornerRadius: CGFloat = 26
    static let edgeFlare: CGFloat = 20
    static let drawerCorner: CGFloat = 24
    static let drawerFillet: CGFloat = 18
    /// Prolongement au-delà de l'écran, pour que le reflet du verre ne trace pas de ligne sur son bord.
    static let edgeBleed: CGFloat = 16
    /// Espace gardé entre un grand volet et le haut ou le bas de l'écran, barre de menus comprise.
    static let screenMargin: CGFloat = 40

    // Couleurs : elles suivent `colorScheme`, sombre par défaut, clair quand la teinte du verre est claire.
    static let opaqueBackground = Color(white: 0.09).opacity(0.97)
    static let primary = Ink(dark: .white, light: Color(white: 0.06))
    static let secondary = Ink(dark: .white.opacity(0.92), light: .black.opacity(0.82), increased: (.white, .black))
    static let selection = Ink(dark: .white, light: Color(white: 0.1))
    static let onSelection = Ink(dark: Color(white: 0.08), light: .white)
    /// Disque un peu plus marqué que le verre : le glyphe reste lisible sur tout arrière-plan.
    static let chip = Ink(dark: .black.opacity(0.3), light: .white.opacity(0.4))
    static let chipRim = Ink(dark: .white.opacity(0.4), light: .black.opacity(0.25))
    static let track = Ink(dark: .white.opacity(0.28), light: .black.opacity(0.22))
    static let separator = Ink(dark: .white.opacity(0.4), light: .black.opacity(0.35))
    static func limit(_ used: Double) -> Color {
        switch used {
        case ..<70: Color(red: 0.36, green: 0.86, blue: 0.5)
        case ..<90: warning
        default: Color(red: 1, green: 0.4, blue: 0.38)
        }
    }
    static let warning = Color(red: 1, green: 0.72, blue: 0.36)
    /// Barre lumineuse : au repos, réunion proche, limite Claude proche.
    static let barLight = Color.white.opacity(0.7)
    static let barMeeting = Color(red: 0x4D / 255, green: 0xA3 / 255, blue: 1)
    static let barLimit = Color(red: 1, green: 0x9F / 255, blue: 0x2E / 255)

    // Typographie
    static let gaugeValue = Font.system(size: 11.5, weight: .medium).monospacedDigit()
    static let symbol = Font.system(size: 16, weight: .medium)
    static let drawerTitle = Font.system(size: 13, weight: .semibold)
    static let drawerNumber = Font.system(size: 24, weight: .medium).monospacedDigit()
    static let drawerBody = Font.system(size: 12)
    static let drawerDetail = Font.system(size: 11).monospacedDigit()

    static let animation = Animation.spring(duration: 0.45, bounce: 0.2)
}

/// Couleur qui dépend de la clarté du verre et de « Augmenter le contraste ».
struct Ink: ShapeStyle {
    var dark: Color
    var light: Color
    var increased: (dark: Color, light: Color)?

    func resolve(in environment: EnvironmentValues) -> Color {
        let isDark = environment.colorScheme == .dark
        if environment.colorSchemeContrast == .increased, let increased { return isDark ? increased.dark : increased.light }
        return isDark ? dark : light
    }
}

extension ModelTint {
    var color: Color {
        switch self {
        case .violet: Color(red: 0.68, green: 0.62, blue: 1)
        case .coral: Color(red: 1, green: 0.48, blue: 0.46)
        case .green: Color(red: 0.36, green: 0.88, blue: 0.67)
        case .amber: Color(red: 1, green: 0.78, blue: 0.4)
        case .gray: Color(white: 0.85)
        }
    }
}
