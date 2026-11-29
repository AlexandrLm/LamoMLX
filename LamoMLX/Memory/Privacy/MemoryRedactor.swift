import Foundation

/// Masks sensitive spans before any text is written to the searchable archive.
/// Unlike `MemoryPrivacyFilter`, which rejects a whole candidate, the redactor
/// keeps the surrounding fact and replaces only the value. It runs on every
/// conversation chunk, because a chunk is raw dialogue that never passed the
/// extraction filter.
nonisolated enum MemoryRedactor {
    static let cardPlaceholder = "[redacted:card]"
    static let numberPlaceholder = "[redacted:number]"
    static let emailPlaceholder = "[redacted:email]"
    static let secretPlaceholder = "[redacted:secret]"

    private struct Rule: Sendable {
        let pattern: NSRegularExpression?
        let replacement: String
        let reason: String

        init(_ pattern: String, _ replacement: String, reason: String) {
            self.pattern = try? NSRegularExpression(pattern: pattern)
            self.replacement = replacement
            self.reason = reason
        }
    }

    private static let rules = [
        // Preserve the label and other lines. Redacting credentials and email
        // first also keeps a long numeric substring from splitting a secret.
        Rule(
            #"(?i)(\b(?:парол[ья]|password|pass|pwd)\b\h*[:：]\h*)\S[^\r\n\u0085\u2028\u2029]*"#,
            "$1\(secretPlaceholder)", reason: "credentials"),
        Rule(#"\bsk-[A-Za-z0-9_-]{16,}"#, secretPlaceholder, reason: "credentials"),
        Rule(#"\bghp_[A-Za-z0-9]{20,}"#, secretPlaceholder, reason: "credentials"),
        Rule(#"\bAKIA[0-9A-Z]{16}\b"#, secretPlaceholder, reason: "credentials"),
        Rule(
            #"\beyJ[A-Za-z0-9_-]*\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#,
            secretPlaceholder, reason: "credentials"),
        Rule(
            #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            emailPlaceholder, reason: "email"),
        Rule(#"\b(?:[0-9]{4}[ -]){3}[0-9]{4}\b"#, cardPlaceholder, reason: "financial"),
        Rule(#"\b[0-9](?:[ -]?[0-9]){12,18}\b"#, cardPlaceholder, reason: "financial"),
        Rule(#"\b\d{11,}\b"#, numberPlaceholder, reason: "long number"),
    ]

    static func redact(_ text: String) -> (text: String, wasRedacted: Bool) {
        var value = text
        for rule in rules {
            guard let regex = rule.pattern else { continue }
            let matches = matches(for: rule, regex: regex, in: value)
            guard !matches.isEmpty else { continue }
            let revised = NSMutableString(string: value)
            for match in matches.reversed() {
                let replacement = regex.replacementString(
                    for: match, in: value, offset: 0, template: rule.replacement)
                revised.replaceCharacters(in: match.range, with: replacement)
            }
            value = revised as String
        }
        return (value, value != text)
    }

    static func reason(for text: String) -> String? {
        for rule in rules {
            guard let regex = rule.pattern else { continue }
            if !matches(for: rule, regex: regex, in: text).isEmpty {
                return rule.reason
            }
        }
        return nil
    }

    private static func matches(
        for rule: Rule, regex: NSRegularExpression, in text: String
    ) -> [NSTextCheckingResult] {
        let results = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard rule.replacement == cardPlaceholder else { return results }
        return results.filter { match in
            guard let range = Range(match.range, in: text) else { return false }
            return MemoryPrivacyFilter.isValidCardNumber(String(text[range].filter(\.isNumber)))
        }
    }
}
