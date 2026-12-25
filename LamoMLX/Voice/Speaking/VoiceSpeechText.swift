import Foundation

/// Turns a model answer into plain spoken text for the synthesizer and the
/// call captions: no markdown, links, fences or list markers.
nonisolated enum VoiceSpeechText {
    static func clean(_ text: String) -> String {
        var result = text
        result = replacing(#"```[\s\S]*?```"#, in: result, with: " ")
        result = replacing(#"\[([^\]]+)\]\([^)]+\)"#, in: result, with: "$1")
        result = replacing(#"(?m)^\s{0,3}(?:#{1,6}|[-*+•]|\d+[.)])\s+"#, in: result, with: "")
        for token in ["**", "__", "`", "*", "#", ">", "|"] {
            result = result.replacingOccurrences(of: token, with: token == "|" ? " " : "")
        }
        result = replacing(#"[ \t]+"#, in: result, with: " ")
        result = replacing(#"\s*\n\s*"#, in: result, with: " ")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the synthesizer reads instead of signs it would skip.
    static func spoken(_ text: String, language: String) -> String {
        switch language.prefix(2) {
        case "ru": return RussianSpeechText.spoken(text)
        case "en": return englishSpoken(text)
        default: return longNumbersSpoken(text, language: String(language.prefix(2)))
        }
    }

    /// English numbers are read well; units and "1,500" are not.
    private static func englishSpoken(_ text: String) -> String {
        var result = replacing(#"(?<=\d),(?=\d{3}(?!\d))"#, in: text, with: "")
        for (unit, name) in englishUnits {
            result = replacing("(?<=\\d)\\s?\(unit)(?![\\p{L}\\d²/])", in: result, with: " \(name)")
        }
        return replacing(#"(?<=\d)\s?[–—]\s?(?=\d)"#, in: result, with: " to ")
    }

    private static let englishUnits: [(String, String)] = [
        ("km/h", "kilometers per hour"), ("m/s", "meters per second"), ("mph", "miles per hour"),
        ("km²", "square kilometers"), ("m²", "square meters"), ("m³", "cubic meters"),
        ("km", "kilometers"), ("cm", "centimeters"), ("mm", "millimeters"),
        ("kg", "kilograms"), ("ml", "milliliters"), ("°C", "degrees Celsius"),
        ("°F", "degrees Fahrenheit"), ("°", "degrees"), ("€", "euros"),
    ]

    /// In other languages the synthesizer loses digits of long numbers.
    private static func longNumbersSpoken(_ text: String, language: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: language)
        return text.replacing(/[0-9]{3,12}/) { match in
            guard let number = Int(match.output),
                let words = formatter.string(from: NSNumber(value: number))
            else { return String(match.output) }
            // German words come with soft hyphens.
            return words.replacingOccurrences(of: "\u{00AD}", with: "")
        }
    }

    private static func replacing(
        _ pattern: String, in text: String, with template: String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(
            in: text, options: [], range: range, withTemplate: template)
    }
}
