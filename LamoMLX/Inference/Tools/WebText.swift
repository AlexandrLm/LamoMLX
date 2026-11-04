import Foundation

/// Converts the HTML returned by search and page requests into readable text.
nonisolated enum WebText {
    static func clean(_ text: String) -> String {
        var result = text
        result = replacing(
            result,
            pattern: #"(?is)<(script|style|noscript|svg|head)[^>]*>.*?</\1>"#,
            with: " "
        )
        result = replacing(result, pattern: #"(?i)<br\s*/?>"#, with: "\n")
        result = replacing(
            result,
            pattern: #"(?i)</(p|div|li|h[1-6]|tr|section|article|blockquote)>"#,
            with: "\n"
        )
        result = replacing(result, pattern: #"(?s)<[^>]+>"#, with: " ")
        result = decodeEntities(result)
        result = replacing(result, pattern: #"[\t\u00A0 ]+"#, with: " ")
        result = replacing(result, pattern: #"\n[ \t]*\n+"#, with: "\n\n")
        result = replacing(result, pattern: #"[ \t]+\n"#, with: "\n")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func title(from html: String) -> String {
        captures(in: html, pattern: #"<title[^>]*>(.*?)</title>"#)
            .first?.first.map(clean) ?? ""
    }

    static func captures(in text: String, pattern: String) -> [[String]] {
        guard let regex = regexes.regex(pattern) else { return [] }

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

    private static let regexes = RegexCache()

    private static func replacing(
        _ text: String, pattern: String, with template: String
    ) -> String {
        guard let regex = regexes.regex(pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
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

        guard let regex = regexes.regex("&#(x[0-9A-Fa-f]+|[0-9]+);") else {
            return result
        }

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

/// The same handful of patterns is compiled for every page; keep them once.
/// Tool calls run one at a time, but the lock also covers concurrent previews
/// and smoke tests.
private final class RegexCache: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: NSRegularExpression] = [:]

    func regex(_ pattern: String) -> NSRegularExpression? {
        lock.lock()
        if let cached = values[pattern] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard
            let regex = try? NSRegularExpression(
                pattern: pattern,
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            )
        else { return nil }

        lock.lock()
        values[pattern] = regex
        lock.unlock()
        return regex
    }
}
