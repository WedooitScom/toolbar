/// Nom lisible dérivé de l'identifiant : `claude-haiku-4-5-20251001` → « Haiku 4.5 ».
enum ModelName {
    static func display(_ id: String) -> String {
        var parts = id.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.removeFirst() == "claude" else { return id }
        if let last = parts.last, last.count == 8, isNumber(last) { parts.removeLast() }

        // Couvre aussi l'ancien ordre : `claude-3-5-sonnet-20241022`.
        let versions = parts.filter { isNumber($0) && $0.count <= 2 }
        let families = parts.filter { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isLetter } }
        guard families.count == 1, (1...2).contains(versions.count),
              families.count + versions.count == parts.count,
              parts.first == families[0] || parts.last == families[0] else { return id }
        return families[0].capitalized + " " + versions.joined(separator: ".")
    }

    private static func isNumber(_ text: Substring) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
