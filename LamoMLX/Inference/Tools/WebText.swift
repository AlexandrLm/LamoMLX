import Foundation

/// Converts the HTML returned by search and page requests into readable text.
nonisolated enum WebText {
    static func clean(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(
            of: "(?is)<(script|style|noscript|svg|head)[^>]*>.*?</\\1>",
            with: " ",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: "(?i)<br\\s*/?>",
            with: "\n",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: "(?i)</(p|div|li|h[1-6]|tr|section|article|blockquote)>",
            with: "\n",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: "(?s)<[^>]+>",
            with: " ",
            options: .regularExpression
        )
        result = decodeEntities(result)
        result = result.replacingOccurrences(
            of: "[\\t\\u00A0 ]+",
            with: " ",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: "\\n[ \\t]*\\n+",
            with: "\n\n",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: "[ \\t]+\\n",
            with: "\n",
            options: .regularExpression
        )
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func title(from html: String) -> String {
        captures(in: html, pattern: #"<title[^>]*>(.*?)</title>"#)
            .first?.first.map(clean) ?? ""
    }

    static func captures(in text: String, pattern: String) -> [[String]] {
        guard
            let regex = try? NSRegularExpression(
                pattern: pattern,
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            )
        else { return [] }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).map { match in
            (1..<match.numberOfRanges).map { group in
                guard let range = Range(match.range(at: group), in: text) else {
                    return ""
                }
                return String(text[range])
            }
        }
    }

    private static func decodeEntities(_ text: String) -> String {
        let named = [
            "&amp;": "&",
            "&quot;": "\"",
            "&#39;": "'",
            "&#x27;": "'",
            "&apos;": "'",
            "&lt;": "<",
            "&gt;": ">",
            "&nbsp;": " ",
        ]
        var result = text
        for (entity, replacement) in named {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }

        guard
            let regex = try? NSRegularExpression(
                pattern: "&#(x[0-9A-Fa-f]+|[0-9]+);"
            )
        else { return result }

        let source = result as NSString
        let matches = regex.matches(
            in: result,
            range: NSRange(location: 0, length: source.length)
        )
        for match in matches.reversed() {
            guard match.numberOfRanges > 1 else { continue }
            let raw = source.substring(with: match.range(at: 1))
            let value: UInt32?
            if raw.hasPrefix("x") {
                value = UInt32(raw.dropFirst(), radix: 16)
            } else {
                value = UInt32(raw, radix: 10)
            }
            guard let value, let scalar = UnicodeScalar(value) else { continue }
            guard let range = Range(match.range, in: result) else { continue }
            result.replaceSubrange(range, with: String(Character(scalar)))
        }
        return result
    }
}
