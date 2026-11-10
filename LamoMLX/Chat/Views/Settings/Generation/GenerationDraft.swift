import Foundation

/// Pure helpers shared by the generation cards. They read a draft instead of
/// an owning view, so the cards stay independent and testable.
nonisolated enum GenerationDraft {
    static let defaults = GenerationSettings.defaults

    static func isSame(_ lhs: Float, _ rhs: Float) -> Bool {
        abs(lhs - rhs) < 0.0001
    }

    static func decimal(_ value: Float) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1)))
    }

    /// True when any numeric parameter differs from the defaults. The system
    /// prompt is not part of this comparison: it lives on its own screen.
    static func isCustomized(_ draft: GenerationSettings) -> Bool {
        !isSame(draft.temperature, defaults.temperature)
            || !isSame(draft.topP, defaults.topP)
            || draft.topK != defaults.topK
            || !isSame(draft.repetitionPenalty, defaults.repetitionPenalty)
            || draft.maxTokens != defaults.maxTokens
            || draft.contextTokens != defaults.contextTokens
    }

    /// Describes the temperature in words for the slider's help text.
    static func temperatureTone(_ temperature: Float) -> String {
        if temperature < 0.35 { return String(localized: "почти без вариативности") }
        if temperature < 0.8 { return String(localized: "умеренное разнообразие") }
        if temperature < 1.3 { return String(localized: "заметное разнообразие") }
        return String(localized: "сильная случайность")
    }
}
