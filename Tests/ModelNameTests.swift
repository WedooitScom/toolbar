import Testing
@testable import ToolbarKit

@Test(arguments: [
    ("claude-opus-5-5", "Opus 5.5"),
    ("claude-haiku-4-5-20251001", "Haiku 4.5"),
    ("claude-sonnet-5", "Sonnet 5"),
    ("claude-fable-5-1", "Fable 5.1"),
    ("claude-3-5-sonnet-20241022", "Sonnet 3.5"),
    // Formes inconnues : identifiant brut.
    ("claude-opus", "claude-opus"),
    ("claude-opus-5-5-preview", "claude-opus-5-5-preview"),
    ("claude-opus-5-5[1m]", "claude-opus-5-5[1m]"),
    ("gpt-5-2", "gpt-5-2"),
    ("", ""),
])
func modelDisplayName(id: String, expected: String) {
    #expect(ModelName.display(id) == expected)
}
