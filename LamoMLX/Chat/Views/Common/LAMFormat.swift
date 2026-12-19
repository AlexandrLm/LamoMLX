import Foundation

/// Shared presentation of numbers, percents and dates. Views pass a value and
/// the number of digits; none of them builds a `FormatStyle` by hand, so
/// rounding, separators and locale stay identical across metrics and settings.
nonisolated enum LAMFormat {
    static func decimal(
        _ value: Double,
        digits: Int = 1,
        locale: Locale = .current
    ) -> String {
        value.formatted(
            .number.precision(.fractionLength(digits)).locale(locale)
        )
    }

    static func decimal(_ value: Int, locale: Locale = .current) -> String {
        value.formatted(.number.locale(locale))
    }

    /// 1 234 → "1,2K", 56 000 → "56K": token counts in tight rows.
    static func compactCount(_ value: Int, locale: Locale = .current) -> String {
        value.formatted(.number.notation(.compactName).precision(.significantDigits(1...2)).locale(locale))
    }

    static func percent(
        _ value: Double,
        digits: Int = 0,
        locale: Locale = .current
    ) -> String {
        value.formatted(
            .percent.precision(.fractionLength(digits)).locale(locale)
        )
    }

    /// "14 марта" — the year is added only when it is not the current one.
    static func dayMonth(_ date: Date, locale: Locale = .current) -> String {
        date.formatted(
            .dateTime.day().month(.abbreviated).locale(locale)
        )
    }

    static func dayMonthYear(_ date: Date, locale: Locale = .current) -> String {
        date.formatted(
            .dateTime.day().month(.abbreviated).year().locale(locale)
        )
    }

    static func monthYear(_ date: Date, locale: Locale = .current) -> String {
        date.formatted(.dateTime.month(.wide).year().locale(locale))
    }
}
