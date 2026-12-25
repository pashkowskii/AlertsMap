import Foundation

/// The language of the names of regions and places.
public enum NameLanguage: Sendable { case ukrainian, english }

extension Region {
    /// In the language of the interface: "Bila Tserkva Raion".
    public func title(in language: NameLanguage) -> String { language == .ukrainian ? title : englishTitle }

    /// English names a region after its town, Ukrainian by an adjective. A few regions are not called after a town at all.
    static func englishTitle(level: RegionLevel, uid: Int?, name: String, town: String) -> String {
        if uid == 29 { return "Crimea" }
        let kind = switch level { case .oblast: name.hasPrefix("м. ") ? "" : " Oblast"; case .raion: " Raion"; case .hromada: " Hromada" }
        return Latin.name(town.isEmpty ? name.split(separator: " ").dropLast().joined(separator: " ") : town) + kind
    }
}

/// Ukrainian names in Latin letters, by the official table (Resolution 55 of the Cabinet of Ministers, 2010).
public enum Latin {
    private static let letters: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "h", "ґ": "g", "д": "d", "е": "e", "є": "ie", "ж": "zh", "з": "z", "и": "y", "і": "i", "ї": "i", "й": "i",
        "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch",
        "ш": "sh", "щ": "shch", "ь": "", "ю": "iu", "я": "ia",
        // Not Ukrainian, but such names do arrive.
        "ы": "y", "э": "e", "ё": "io", "ъ": "",
    ]
    private static let firstLetters: [Character: String] = ["є": "ye", "ї": "yi", "й": "y", "ю": "yu", "я": "ya"]
    private static let apostrophes: Set<Character> = ["'", "’", "ʼ", "`", "‘"]

    public static func name(_ text: String) -> String {
        var result = "", previous: Character?
        for character in text {
            defer { previous = character }
            // The apostrophe is left out: "Znamianka".
            if apostrophes.contains(character), previous?.isLetter == true { continue }
            guard let small = character.lowercased().first, var latin = letters[small] else { result.append(character); continue }
            if previous.map({ !$0.isLetter && !apostrophes.contains($0) }) ?? true { latin = firstLetters[small] ?? latin }
            // "Zghurivka": "zh" would be another letter.
            if small == "г", previous?.lowercased() == "з" { latin = "gh" }
            result += character.isUppercase ? latin.prefix(1).uppercased() + latin.dropFirst() : latin
        }
        return result
    }
}
