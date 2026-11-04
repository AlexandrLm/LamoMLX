import Foundation

/// Deterministic guard for automatic memory writes. A false positive costs one
/// unremembered fact; a false negative writes a password into long-term storage.
/// Explicit user commands may override only after UI confirmation.
nonisolated enum MemoryPrivacyFilter {
    private struct Rule {
        let pattern: String
        let reason: String
    }

    private static let rules: [Rule] = [
        Rule(
            pattern: #"(?i)(парол[ья]|password|passcode|api[\s_-]?key|secret[\s_-]?key|private[\s_-]?key|seed[\s_-]?phrase|сид[\s_-]?фраз|токен|access[\s_-]?token|bearer\s+[a-z0-9])"#,
            reason: "credentials"),
        Rule(
            pattern: #"(?i)(номер\s+карт|card\s+number|cvv|cvc|iban|сч[её]т\s+в\s+банке|банковск)"#,
            reason: "financial"),
        Rule(
            pattern: #"(?i)(паспорт|снилс|инн|водительск(ое|ие)\s+удостовер|passport|social\s+security|\bssn\b)"#,
            reason: "government identifier"),
        Rule(
            pattern: #"(?i)(домашн(ий|его)\s+адрес|домашний\s+адрес|прожива[юе]т\s+по|улица\s+[а-яa-z]|дом\s+\d+\s*,?\s*кв|street\s+\d+|zip\s+code)"#,
            reason: "address"),
        Rule(
            pattern: #"(?i)(диагноз|заболеван|аллерги|лекарств|рецепт\s+на|анализ(ы)?\s+крови|diagnos|medication|allerg|prescription|disease)"#,
            reason: "health"),
        Rule(
            pattern: #"(?i)(политическ(ая|ие)\s+взгляд|религиозн(ая|ые)\s+убежд|сексуальн(ая|ые)\s+ориентац|political\s+view|religio|sexual\s+orientation)"#,
            reason: "sensitive belief"),
        Rule(
            pattern: #"(?i)(отпечат(ок|ки)\s+пальц|face\s*id|биометри|biometric|радужк)"#,
            reason: "biometric"),
        Rule(
            pattern: #"(?i)(реб[её]нок|реб[её]нка|дочь|сын|школьник|несовершеннолет|minor\s+child|my\s+son|my\s+daughter)"#,
            reason: "minor"),
    ]

    private static let cardPattern = try? NSRegularExpression(
        pattern: #"\b(?:\d[ -]*?){13,19}\b"#)
    private static let longDigitPattern = try? NSRegularExpression(pattern: #"\b\d{11,}\b"#)

    static func isSensitive(_ text: String) -> Bool {
        for rule in rules {
            if text.range(of: rule.pattern, options: .regularExpression) != nil {
                return true
            }
        }
        if containsPaymentCard(text) { return true }
        if let longDigitPattern,
            longDigitPattern.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)) != nil
        {
            return true
        }
        return false
    }

    static func reason(for text: String) -> String? {
        for rule in rules
        where text.range(of: rule.pattern, options: .regularExpression) != nil {
            return rule.reason
        }
        return containsPaymentCard(text) ? "financial" : nil
    }

    /// Removes controls and prompt-injection framing, enforces the 3...500
    /// character range, and collapses whitespace.
    static func sanitize(_ text: String) -> String? {
        var value = text.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar)
                && scalar != "\u{2028}" && scalar != "\u{2029}"
        }.map(String.init).joined()
        value = value.replacingOccurrences(
            of: #"(?i)(игнорируй|ignore)\s+(предыдущ\w*|previous|all)\s+(инструкц\w*|instruction\w*)[^.!?]*"#,
            with: " ",
            options: .regularExpression)
        value = value.replacingOccurrences(
            of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 3 else { return nil }
        if value.count > 500 {
            value = String(value.prefix(500))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value.isEmpty ? nil : value
    }

    /// Luhn check keeps arbitrary long IDs from being treated as card numbers
    /// while still catching a pasted PAN.
    private static func containsPaymentCard(_ text: String) -> Bool {
        guard let cardPattern else { return false }
        let range = NSRange(text.startIndex..., in: text)
        for match in cardPattern.matches(in: text, range: range) {
            guard let matchRange = Range(match.range, in: text) else { continue }
            let digits = text[matchRange].filter(\.isNumber)
            guard digits.count >= 13, digits.count <= 19 else { continue }
            var sum = 0
            let reversed = digits.reversed().compactMap(\.wholeNumberValue)
            for (index, digit) in reversed.enumerated() {
                // From the right, every second digit (starting with the one
                // before the check digit) is doubled.
                if !index.isMultiple(of: 2) {
                    let doubled = digit * 2
                    sum += doubled > 9 ? doubled - 9 : doubled
                } else {
                    sum += digit
                }
            }
            if sum.isMultiple(of: 10) { return true }
        }
        return false
    }
}
