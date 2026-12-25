import Foundation

nonisolated extension Locale {
    /// Numbers and dates follow the language of the interface, not the region:
    /// Russian text with a Korean region would mix "1,0" and "305.4".
    static let interface = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "ru")
}

/// Shared presentation of numbers, percents and dates. Views pass a value and
/// the number of digits; none of them builds a `FormatStyle` by hand, so
/// rounding, separators and locale stay identical across metrics and settings.
nonisolated enum LAMFormat {
    static func decimal(
        _ value: Double,
        digits: Int = 1,
        locale: Locale = .interface
    ) -> String {
        value.formatted(
            .number.precision(.fractionLength(digits)).locale(locale)
        )
    }

    static func decimal(_ value: Int, locale: Locale = .interface) -> String {
        value.formatted(.number.locale(locale))
    }

    /// 1 234 → "1,2K", 56 000 → "56K": token counts in tight rows.
    static func compactCount(_ value: Int, locale: Locale = .interface) -> String {
        value.formatted(.number.notation(.compactName).precision(.significantDigits(1...2)).locale(locale))
    }

    static func percent(
        _ value: Double,
        digits: Int = 0,
        locale: Locale = .interface
    ) -> String {
        value.formatted(
            .percent.precision(.fractionLength(digits)).locale(locale)
        )
    }

    /// "1:05": a place in a recording.
    static func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond))
    }

    /// "14 марта" — the year is added only when it is not the current one.
    static func dayMonth(_ date: Date, locale: Locale = .interface) -> String {
        date.formatted(
            .dateTime.day().month(.abbreviated).locale(locale)
        )
    }

    static func dayMonthYear(_ date: Date, locale: Locale = .interface) -> String {
        date.formatted(
            .dateTime.day().month(.abbreviated).year().locale(locale)
        )
    }

    static func monthYear(_ date: Date, locale: Locale = .interface) -> String {
        date.formatted(.dateTime.month(.wide).year().locale(locale))
    }
}
