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

    /// Values live on the sliders and presets below; the hero only says
    /// whether they still follow the model's recommendation.
    private var hero: some View {
        SettingsHeroCard(
            icon: "slider.horizontal.3",
            title: String(localized: "Характер ответов"),
            summary:
                String(localized: "Рекомендации модели задают сэмплинг, а лимиты — сколько модель может сказать и удержать в контексте."),
            status: SettingsHeroStatus(
                label: isCustomized ? String(localized: "Изменены") : String(localized: "Рекомендуемые"),
                tint: isCustomized ? LAMColor.textPrimary : LAMColor.textSecondary,
                isActive: isCustomized
            )
        )
    }
}

#if DEBUG
    #Preview("Генерация") {
        @Previewable @State var draft = ModelVariant.fourBit.recommendedSettings(
            physicalMemory: 8 << 30)
        NavigationStack {
            SettingsGenerationView(draft: $draft, variant: .fourBit, physicalMemory: 8 << 30)
        }
    }
#endif
