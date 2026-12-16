import SwiftUI

/// Sampling, output length and context budget for the next answers. Controls
/// are grouped by what they affect: response variety, answer size, memory.
///
/// The screen only composes the cards; each card owns its own section and
/// receives the draft it edits.
struct SettingsGenerationView: View {
    @Binding var draft: GenerationSettings
    let variant: ModelVariant
    var physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)

    var body: some View {
        SettingsScreen(title: String(localized: "Генерация")) {
            VStack(spacing: 14) {
                hero
                GenerationSamplingCard(draft: $draft, variant: variant)
                GenerationOutputCard(
                    draft: $draft,
                    variant: variant,
                    physicalMemory: physicalMemory
                )
            }
        }
    }

    // MARK: - Hero

    private var isCustomized: Bool {
        GenerationDraft.isCustomized(
            draft, for: variant, physicalMemory: physicalMemory)
    }

    private var hero: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Генерация"),
            icon: "slider.horizontal.3",
            title: String(localized: "Характер ответов"),
            summary:
                String(localized: "Рекомендации модели задают сэмплинг, а лимиты — сколько модель может сказать и удержать в контексте."),
            status: SettingsHeroStatus(
                label: isCustomized ? String(localized: "Изменены") : String(localized: "Рекомендуемые"),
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
