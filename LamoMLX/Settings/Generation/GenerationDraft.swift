import Foundation

/// Pure helpers shared by the generation cards. They read a draft instead of
/// an owning view, so the cards stay independent and testable.
nonisolated enum GenerationDraft {
    static func isSame(_ lhs: Float, _ rhs: Float) -> Bool {
        abs(lhs - rhs) < 0.0001
    }

    static func decimal(_ value: Float) -> String {
        LAMFormat.decimal(Double(value))
    }

    /// Recommended numeric settings for the active model on this device.
    static func recommendedSettings(
        for variant: ModelVariant,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> GenerationSettings {
        variant.recommendedSettings(physicalMemory: physicalMemory)
    }

    /// True when only sampling values match the model recommendation.
    static func isRecommendedSampling(
        _ draft: GenerationSettings,
        for variant: ModelVariant
    ) -> Bool {
        draft.matchesSampling(variant.recommendedSampling)
    }

    /// True when any numeric parameter differs from the model's
    /// recommendation on this device. The system prompt is not part of this
    /// comparison: it lives on its own screen.
    static func isCustomized(
        _ draft: GenerationSettings,
        for variant: ModelVariant,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> Bool {
        let recommended = recommendedSettings(
            for: variant, physicalMemory: physicalMemory)
        return !isSame(draft.temperature, recommended.temperature)
            || !isSame(draft.topP, recommended.topP)
            || draft.topK != recommended.topK
            || !isSame(draft.repetitionPenalty, recommended.repetitionPenalty)
            || draft.maxTokens != recommended.maxTokens
            || draft.contextTokens != recommended.contextTokens
            || draft.thinkingEnabled != recommended.thinkingEnabled
            || draft.compressLongContext != recommended.compressLongContext
    }

    /// Describes the temperature in words for the slider's help text.
    static func temperatureTone(_ temperature: Float) -> String {
        if temperature < 0.35 { return String(localized: "почти без вариативности") }
        if temperature < 0.8 { return String(localized: "умеренное разнообразие") }
        if temperature < 1.3 { return String(localized: "заметное разнообразие") }
        return String(localized: "сильная случайность")
    }
}
