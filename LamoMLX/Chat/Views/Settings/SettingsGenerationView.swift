import SwiftUI

/// Sampling, output length and context budget for the next answers. Controls
/// are grouped by what they affect: response variety, answer size, memory.
///
/// The screen only composes the cards; each card owns its own section and
/// receives the draft it edits.
struct SettingsGenerationView: View {
    @Binding var draft: GenerationSettings
    let weightsBytes: Int
    var geometry: ModelGeometry = .lfm3
    var maxContextTokens: Int = 262_144

    var body: some View {
        SettingsScreen(title: String(localized: "Генерация")) {
            VStack(spacing: 14) {
                hero
                GenerationSamplingCard(draft: $draft)
                GenerationOutputCard(
                    draft: $draft,
                    weightsBytes: weightsBytes,
                    geometry: geometry,
                    maxContextTokens: maxContextTokens
                )
            }
        }
    }

    // MARK: - Hero

    private var isCustomized: Bool {
        GenerationDraft.isCustomized(draft)
    }

    private var hero: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Генерация"),
            icon: "slider.horizontal.3",
            title: String(localized: "Характер ответов"),
            summary:
                String(localized: "Профиль задаёт характер ответов, сэмплинг — разнообразие, а лимиты — сколько модель может сказать и удержать в контексте."),
            status: SettingsHeroStatus(
                label: isCustomized ? String(localized: "Изменены") : String(localized: "По умолчанию"),
                tint: isCustomized ? LAMColor.textPrimary : LAMColor.textSecondary,
                isActive: isCustomized
            )
        ) {
            LAMTag(text: "T \(GenerationDraft.decimal(draft.temperature))")
                .fixedSize()
            LAMTag(text: "top-p \(GenerationDraft.decimal(draft.topP))")
                .fixedSize()
            LAMTag(text: String(localized: "\(draft.maxTokens.formatted()) ток."))
                .fixedSize()
            LAMTag(text: "\(draft.contextTokens / 1024)K")
                .fixedSize()
        }
    }
}
