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

    static let elevatedPressure = 0.65
    static let criticalPressure = 0.85

    // MARK: - Context

    static func pressure(_ fraction: Double) -> Pressure {
        guard fraction.isFinite else { return .normal }
        if fraction > criticalPressure { return .critical }
        if fraction > elevatedPressure { return .elevated }
        return .normal
    }

    /// A little of a large window is "0,3 %", not zero.
    static func contextShare(_ fraction: Double, locale: Locale = .interface) -> String {
        LAMFormat.percent(fraction, digits: fraction > 0 && fraction < 0.01 ? 1 : 0, locale: locale)
    }

    /// Clamped ratio used by progress bars and gauges.
    static func share(_ value: Int, of limit: Int) -> Double {
        let safeLimit = max(limit, 1)
        let safeValue = max(value, 0)
        return min(1, Double(safeValue) / Double(safeLimit))
    }

    // MARK: - Layers

    static func layers(_ count: Int) -> String {
        String(localized: "\(count) слоёв")
    }

    // MARK: - Values

    /// Nil means "not available"; zero is a real reading and formats as zero.
    /// Byte formatting itself lives in `ByteSizeFormatter` so settings and
    /// metrics screens cannot drift apart.
    static func bytes(_ value: Int?, locale: Locale = .interface) -> String {
        guard let value else { return "—" }
        return ByteSizeFormatter.label(value, locale: locale)
    }

    static func speed(_ tokensPerSecond: Double?, locale: Locale = .interface) -> String {
        guard let value = tokensPerSecond, value.isFinite, value >= 0 else { return "—" }
        return value.formatted(
            .number.precision(.fractionLength(1)).locale(locale)
        )
    }

    /// "0,6 с", "42 с", "3 мин 12 с". Tenths matter only while they can be felt.
    static func seconds(_ value: Double?, locale: Locale = .interface) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        if value < 9.95 {
            let amount = LAMFormat.decimal(value, digits: 1, locale: locale)
            return String(localized: "\(amount) с")
        }
        let whole = Int(value.rounded())
        if whole < 60 { return String(localized: "\(whole) с") }
        let minutes = whole / 60
        if minutes < 60 {
            let rest = whole % 60
            return rest == 0
                ? String(localized: "\(minutes) мин")
                : String(localized: "\(minutes) мин \(rest) с")
        }
        let rest = minutes % 60
        return rest == 0
            ? String(localized: "\(minutes / 60) ч")
            : String(localized: "\(minutes / 60) ч \(rest) мин")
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

    static func stopReason(_ reason: InferenceInfo.StopReason?) -> String {
        guard let reason else { return "—" }
        return switch reason {
        case .stop: String(localized: "Завершён")
        case .length: String(localized: "Лимит токенов")
        case .cancelled: String(localized: "Остановлен")
        case .interrupted: String(localized: "Прерван в фоне")
        }
    }
}
