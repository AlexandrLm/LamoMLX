import SwiftUI

/// Sampling, output length and context budget for the next answers. Controls
/// are grouped by what they affect: response variety, answer size, memory.
///
/// The sections live in `SettingsGenerationView+Hero`, `+Output` and `+Memory`
/// so each file stays small; members they share are declared here.
struct SettingsGenerationView: View {
    @Binding var draft: GenerationSettings
    let weightsBytes: Int

    var body: some View {
        SettingsScreen(title: String(localized: "Генерация")) {
            VStack(spacing: 10) {
                hero
                samplingCard
                outputCard
            }
        }
    }

    // MARK: - Shared state

    var defaults: GenerationSettings { .defaults }

    var isCustomized: Bool {
        let base = defaults
        return !isSame(draft.temperature, base.temperature)
            || !isSame(draft.topP, base.topP)
            || draft.topK != base.topK
            || !isSame(draft.repetitionPenalty, base.repetitionPenalty)
            || draft.maxTokens != base.maxTokens
            || draft.contextTokens != base.contextTokens
    }

    func decimal(_ value: Float) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1)))
    }

    func isSame(_ lhs: Float, _ rhs: Float) -> Bool {
        abs(lhs - rhs) < 0.0001
    }

    /// Keeps the prompt when the numeric settings go back to their defaults.
    func resetSettings() {
        var reset = GenerationSettings.defaults
        reset.systemPrompt = draft.systemPrompt
        draft = reset
    }
}
