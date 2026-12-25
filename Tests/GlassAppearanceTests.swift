import SwiftUI
import Testing
@testable import ToolbarKit

struct GlassAppearanceTests {
    @Test func tintSurvivesStorage() {
        #expect(GlassTint(hex: "#2F7BFF")?.hex == "#2F7BFF")
        #expect(GlassTint(Color(red: 1, green: 0.5, blue: 0))?.hex == "#FF8000")
    }

    @Test(arguments: ["", "2F7BFF", "#2F7BF", "#GGGGGG"]) func invalidTintIsNeutral(hex: String) {
        #expect(GlassTint(hex: hex) == nil)
    }

    @Test func presetsKeepLightText() {
        for preset in GlassTint.presets {
            let appearance = GlassAppearance(transparency: 1, tint: GlassTint(hex: preset.hex))
            #expect(!appearance.needsDarkText(increasedContrast: false), "\(preset.name)")
            #expect((appearance.tint == nil) == preset.hex.isEmpty)
        }
    }

    @Test func lightTintSwitchesToDarkTextUnlessVeiled() {
        var appearance = GlassAppearance(tint: GlassTint(hex: "#FFF0A0"))
        #expect(appearance.needsDarkText(increasedContrast: false))
        #expect(!appearance.needsDarkText(increasedContrast: true))
        appearance.transparency = 0
        #expect(!appearance.needsDarkText(increasedContrast: false))
    }

    @Test func defaultIsAlmostClear() {
        #expect(GlassAppearance().scrim(increasedContrast: false) < 0.05)
        #expect(GlassAppearance(transparency: 0).scrim(increasedContrast: false) == 0.75)
    }
}
