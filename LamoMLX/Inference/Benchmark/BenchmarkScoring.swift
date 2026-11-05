import Foundation

nonisolated enum BenchmarkScoring {
    static func matches(_ answer: String, check: BenchmarkCheck) -> Bool {
        switch check {
        case .number(let expected):
            return numbers(in: answer).contains(expected)
        case .finalNumber(let expected):
            return numbers(in: answer).last == expected
        case .contains(let expected):
            return normalized(answer).contains(normalized(expected))
        case .oneOf(let options):
            return matchesOption(answer, options: options)
        case .allWords(let words):
            return containsAll(answer, words: words)
        case .boundedWords(let words, let maxWords):
            let text = normalized(answer)
            guard !text.isEmpty else { return false }
            let count = text.split(separator: " ").count
            return count <= maxWords && words.allSatisfy {
                text.contains(normalized($0))
            }
        case .exact(let expected):
            return normalized(answer) == normalized(expected)
        case .wordCount(let expected):
            return normalized(answer).split(separator: " ").count == expected
        case .json(let fields):
            return matchesJSON(answer, fields: fields, strict: false)
        case .jsonStrict(let fields):
            return matchesJSON(answer, fields: fields, strict: true)
        }
    }

    static func normalized(_ text: String) -> String {
        text
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: "[^a-zа-я0-9]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func matchesOption(_ answer: String, options: [String]) -> Bool {
        let text = normalized(answer)
        guard !text.isEmpty else { return false }
        let options = options.map { normalized($0) }
        if options.contains(text) { return true }
        let words = text.split(separator: " ").map(String.init)
        // "Нет, не следует" should match the option "нет": the first word
        // carries the verdict and the rest is an explanation.
        if let first = words.first, options.contains(first) { return true }
        // "typeof null возвращает object" still answers the question. A single
        // word option counts when it appears as a whole word, not as a
        // substring of a different one.
        return options.contains { option in
            !option.contains(" ") && words.contains(option)
        }
    }

    private static func containsAll(_ answer: String, words: [String]) -> Bool {
        let text = normalized(answer)
        return !text.isEmpty
            && words.allSatisfy { text.contains(normalized($0)) }
    }

    private static func numbers(in text: String) -> [Int] {
        let source = text.replacingOccurrences(of: "−", with: "-")
        guard
            let regex = try? NSRegularExpression(pattern: "-?[0-9]+")
        else { return [] }

        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        return regex.matches(in: source, range: range).compactMap { match in
            guard let range = Range(match.range, in: source) else { return nil }
            return Int(source[range])
        }
    }

    private static func matchesJSON(
        _ answer: String,
        fields: [String: String],
        strict: Bool
    ) -> Bool {
        guard let payload = jsonPayload(in: answer, strict: strict) else { return false }
        guard
            let data = payload.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }

        for (key, expected) in fields {
            guard let value = object[key], let actual = stringValue(value) else {
                return false
            }
            if normalized(actual) != normalized(expected) {
                return false
            }
        }
        return true
    }

    /// Extracts the JSON object. Strict mode rejects surrounding prose, which
    /// is exactly the failure mode of a model that adds "Вот JSON:" first.
    private static func jsonPayload(in answer: String, strict: Bool) -> String? {
        var text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if strict {
            guard text.hasPrefix("{"), text.hasSuffix("}") else { return nil }
            return text
        }
        guard let start = text.firstIndex(of: "{"),
            let end = text.lastIndex(of: "}"),
            start <= end
        else { return nil }
        return String(text[start...end])
    }

    private static func stringValue(_ value: Any) -> String? {
        if let string = value as? String {
            return string
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
    }
}
