import Foundation
import NaturalLanguage

/// The language to search in. Short queries fool a general recognizer
/// ("Python 3.14 release date" may come out as any language), so Latin text is
/// only compared with English and the languages the user reads.
nonisolated enum SearchLanguage {
    static func code(
        for query: String, preferred: [String] = Locale.preferredLanguages
    ) -> String {
        let letters = query.unicodeScalars.filter(\.properties.isAlphabetic)
        if letters.contains(where: { (0x0400...0x04FF).contains($0.value) }) {
            return cyrillic(query.lowercased())
        }
        let recognizer = NLLanguageRecognizer()
        if letters.allSatisfy({ $0.value < 0x0250 }) {
            let known = preferred.compactMap {
                Locale(identifier: $0).language.languageCode?.identifier
            }
            recognizer.languageConstraints = [.english] + known.map(NLLanguage.init(rawValue:))
        }
        recognizer.processString(query)
        let found = recognizer.dominantLanguage?.rawValue ?? "en"
        // "zh-Hans" → "zh".
        let base = String(found.prefix { $0 != "-" })
        return base == "nb" ? "no" : base
    }

    private static func cyrillic(_ query: String) -> String {
        if query.contains("ў") { return "be" }
        if query.contains(where: { "іїєґ".contains($0) }) { return "uk" }
        return "ru"
    }
}
