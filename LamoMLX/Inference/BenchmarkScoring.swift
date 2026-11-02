import Foundation

nonisolated enum BenchmarkScoring {
    static func matches(_ answer: String, check: BenchmarkCheck) -> Bool {
        switch check {
        case .number(let expected):
            return numbers(in: answer).contains(expected)
        case .contains(let expected):
            return normalized(answer).contains(normalized(expected))
        case .allWords(let words):
            let text = normalized(answer)
            return words.allSatisfy { text.contains(normalized($0)) }
        case .json(let fields):
            return matchesJSON(answer, fields: fields)
        }
    }

    static func normalized(_ text: String) -> String {
        text
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: "[^a-zа-я0-9]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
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

    private static func matchesJSON(_ answer: String, fields: [String: String]) -> Bool {
        guard let start = answer.firstIndex(of: "{"),
            let end = answer.lastIndex(of: "}"),
            start <= end
        else { return false }

        let payload = String(answer[start...end])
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
