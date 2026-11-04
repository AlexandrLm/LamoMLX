import Foundation

/// Formatting and arithmetic shared by the metrics cards. Keeping this out of
/// the view makes edge cases — zero, NaN, negative values, Russian plurals —
/// testable without rendering SwiftUI.
nonisolated enum MetricsFormatter {
    /// How close the transcript is to the context budget. The view maps this
    /// to colors; the number itself never depends on color alone.
    enum Pressure: Equatable {
        case normal
        case elevated
        case critical
    }

    /// UTF-8 bytes per token for mixed Russian and English text. This is only
    /// an estimate, so the UI labels token counts with ≈.
    static let bytesPerToken = 4
    static let elevatedPressure = 0.65
    static let criticalPressure = 0.85

    // MARK: - Context

    static func pressure(_ fraction: Double) -> Pressure {
        guard fraction.isFinite else { return .normal }
        if fraction > criticalPressure { return .critical }
        if fraction > elevatedPressure { return .elevated }
        return .normal
    }

    static func contextFraction(tokens: Int, limit: Int) -> Double {
        share(tokens, of: limit)
    }

    /// Clamped ratio used by progress bars and gauges.
    static func share(_ value: Int, of limit: Int) -> Double {
        let safeLimit = max(limit, 1)
        let safeValue = max(value, 0)
        return min(1, Double(safeValue) / Double(safeLimit))
    }

    static func percent(_ fraction: Double) -> Int {
        guard fraction.isFinite else { return 0 }
        return Int((min(max(fraction, 0), 1) * 100).rounded())
    }

    static func estimatedTokens(utf8Bytes: Int) -> Int {
        max(0, utf8Bytes) / bytesPerToken
    }

    static func estimatedTokens(text: String) -> Int {
        estimatedTokens(utf8Bytes: text.utf8.count)
    }

    // MARK: - Russian plurals

    static func layers(_ count: Int) -> String {
        plural(count, one: "слой", few: "слоя", many: "слоёв")
    }

    static func symbols(_ count: Int) -> String {
        plural(count, one: "символ", few: "символа", many: "символов")
    }

    static func plural(_ count: Int, one: String, few: String, many: String) -> String {
        let mod100 = abs(count) % 100
        let mod10 = mod100 % 10
        let word: String
        if (11...14).contains(mod100) {
            word = many
        } else if mod10 == 1 {
            word = one
        } else if (2...4).contains(mod10) {
            word = few
        } else {
            word = many
        }
        return "\(count) \(word)"
    }

    // MARK: - Values

    /// Nil means "not available"; zero is a real reading and formats as zero.
    static func bytes(_ value: Int?, locale: Locale = .current) -> String {
        guard let value else { return "—" }
        let bytes = max(0, value)
        return Int64(bytes).formatted(
            .byteCount(style: .memory).locale(locale)
        )
    }

    static func speed(_ tokensPerSecond: Double?, locale: Locale = .current) -> String {
        guard let value = tokensPerSecond, value.isFinite, value >= 0 else { return "—" }
        return value.formatted(
            .number.precision(.fractionLength(1)).locale(locale)
        )
    }

    static func energy(_ joules: Double?, locale: Locale = .current) -> String {
        guard let joules, joules.isFinite, joules >= 0 else { return "—" }
        if joules == 0 { return String(localized: "0 \(String(localized: "мДж"))") }

        let millijoules = joules * 1000
        if millijoules < 1 {
            return String(localized: "<1 мДж")
        }
        if millijoules < 999.5 {
            let amount = Int(millijoules.rounded())
                .formatted(.number.locale(locale))
            return String(localized: "\(amount) \(String(localized: "мДж"))")
        }

        let fractionDigits = joules < 10 ? 2 : 1
        let amount = joules.formatted(
            .number.precision(.fractionLength(fractionDigits)).locale(locale)
        )
        return String(localized: "\(amount) \(String(localized: "Дж"))")
    }

    static func batteryLevel(_ level: Double?) -> String {
        guard let level, level.isFinite, level >= 0 else { return "—" }
        let clamped = min(level, 1)
        return "\(Int((clamped * 100).rounded()))%"
    }

    static func batteryDelta(_ delta: Double?, locale: Locale = .current) -> String {
        guard let delta, delta.isFinite else { return "—" }
        let magnitude = abs(delta)
        guard magnitude >= 0.5 else { return String(localized: "без изменений") }

        // Keep a decimal for sub-1.5-point changes; rounding 0.5 to "0"
        // would turn a real drop into a meaningless "+0%".
        let fractionDigits = magnitude < 1.5 ? 1 : 0
        let points = magnitude.formatted(
            .number.precision(.fractionLength(fractionDigits)).locale(locale)
        )
        return "\(delta < 0 ? "−" : "+")\(points)%"
    }

    static func thermal(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: String(localized: "Норма")
        case .fair: String(localized: "Тепло")
        case .serious: String(localized: "Горячо")
        case .critical: String(localized: "Перегрев")
        @unknown default: "—"
        }
    }
}
