import SwiftUI

/// Transparence et couleur du verre. La languette lit les mêmes réglages : l'effet est immédiat.
struct AppearanceSection: View {
    @AppStorage(GlassAppearance.transparencyKey) private var transparency = GlassAppearance.defaultTransparency
    @AppStorage(GlassAppearance.tintKey) private var tintHex = ""

    private var customColor: Binding<Color> {
        Binding { GlassTint(hex: tintHex)?.color ?? .gray } set: { tintHex = GlassTint($0)?.hex ?? tintHex }
    }

    var body: some View {
        Section("Apparence") {
            Slider(value: $transparency, in: 0...1) {
                Text("Transparence")
            } minimumValueLabel: {
                Text("Sombre").font(.caption)
            } maximumValueLabel: {
                Text("Claire").font(.caption)
            }
            LabeledContent("Couleur du verre") {
                HStack(spacing: 8) {
                    ForEach(GlassTint.presets) { swatch($0) }
                }
            }
            ColorPicker("Couleur libre", selection: customColor, supportsOpacity: false)
            Button("Rétablir") {
                transparency = GlassAppearance.defaultTransparency
                tintHex = ""
            }
            .disabled(transparency == GlassAppearance.defaultTransparency && tintHex.isEmpty)
        }
    }

    private func swatch(_ preset: GlassTint.Preset) -> some View {
        let isSelected = preset.hex == tintHex
        return Button { tintHex = preset.hex } label: {
            Circle()
                .fill(GlassTint(hex: preset.hex)?.color ?? Color(white: 0.75))
                .frame(width: 20, height: 20)
                .overlay { Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.5) }
                .padding(3)
                .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2).opacity(isSelected ? 1 : 0) }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(preset.name)
        .accessibilityLabel(preset.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
