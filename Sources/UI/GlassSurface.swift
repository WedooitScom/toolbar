import SwiftUI

enum SurfaceMaterial: Equatable {
    /// Verre natif, macOS 26 et plus.
    case glass
    /// Flou classique, macOS 15 à 25.
    case blur
    /// Fond presque opaque, pour « Réduire la transparence ».
    case opaque

    static func preferred(reduceTransparency: Bool) -> Self {
        if reduceTransparency { return .opaque }
        if #available(macOS 26, *) { return .glass }
        return .blur
    }
}

/// Matière de la languette : une seule surface, dont seule la forme change.
struct GlassSurface: View {
    let outline: EdgeOutline
    let material: SurfaceMaterial
    let appearance: GlassAppearance
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            // Le verre natif porte sa propre ombre ; rien ne doit se trouver derrière lui.
            if material != .glass { shadow }
            switch material {
            case .glass:
                if #available(macOS 26, *) { Color.clear.glassEffect(.clear.tint(tint), in: outline) }
            case .blur:
                BehindWindowBlur().clipShape(outline)
                if let tint { outline.fill(tint) }
            case .opaque:
                outline.fill(Theme.opaqueBackground)
                if let tint { outline.fill(tint.opacity(0.6)) }
            }
            if material != .opaque {
                outline.fill(.black.opacity(appearance.scrim(increasedContrast: contrast == .increased)))
            }
            // Couleur unie : un dégradé serait recalculé par le processeur à chaque image de l'animation.
            outline.stroke(.white.opacity(contrast == .increased ? 0.8 : 0.32), lineWidth: 1)
        }
        // Le panneau n'est jamais la fenêtre active : sans cela, la matière prendrait son aspect inactif.
        .environment(\.appearsActive, true)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var tint: Color? { appearance.tint?.color.opacity(GlassAppearance.tintStrength) }

    /// Ombre extérieure seulement, évidée pour ne pas assombrir le verre.
    private var shadow: some View {
        outline.fill(.black)
            .shadow(color: .black.opacity(0.3), radius: 9, y: 2)
            .overlay { outline.fill(.black).blendMode(.destinationOut) }
            .compositingGroup()
    }
}

private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Pastille ou capsule de verre : remplissage translucide et fin liseré, pleine si sélectionnée.
struct GlassChip<S: InsettableShape>: View {
    let shape: S
    var isSelected = false

    var body: some View {
        shape.fill(isSelected ? Theme.selection : Theme.chip)
            .overlay { if !isSelected { shape.strokeBorder(Theme.chipRim, lineWidth: 0.75) } }
    }
}

extension View {
    /// Contour diffus qui détache le texte de l'arrière-plan sans assombrir le verre.
    func legibleOnGlass() -> some View { modifier(LegibleOnGlass()) }
}

private struct LegibleOnGlass: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let halo = scheme == .dark ? Color.black : .white
        content
            .shadow(color: halo.opacity(0.55), radius: 0.8, y: 0.5)
            .shadow(color: halo.opacity(0.4), radius: 4)
    }
}
