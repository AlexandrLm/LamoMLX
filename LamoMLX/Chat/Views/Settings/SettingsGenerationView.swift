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
            // No hero: the sampling card already says whether the model's
            // recommendation is in force, and reset lives in the toolbar.
            VStack(spacing: 10) {
                familyNote
                GenerationReasoningCard(draft: $draft, variant: variant)
                GenerationSamplingCard(draft: $draft, variant: variant)
                GenerationOutputCard(
                    draft: $draft,
                    variant: variant,
                    physicalMemory: physicalMemory
                )

                Text(String(localized: "Применяется к следующему ответу"))
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    reset()
                } label: {
                    Text(String(localized: "Сбросить"))
                }
                .disabled(!isCustomized)
                .help(
                    String(
                        localized:
                            "Вернуть рекомендованные для модели параметры, сохранив системный промпт"
                    )
                )
            }
        }
    }

    /// Parameters are remembered per family; saying so up front explains
    /// why switching models changes them.
    private var familyNote: some View {
        let title = ModelCatalog.family(for: variant)?.title ?? variant.title
        return Label(
            String(localized: "Параметры для \(title). У каждого семейства моделей — свои."),
            systemImage: "square.stack.3d.up"
        )
        .font(.system(.caption))
        .foregroundStyle(LAMColor.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private var isCustomized: Bool {
        GenerationDraft.isCustomized(
            draft, for: variant, physicalMemory: physicalMemory)
    }

    /// Keeps the prompt when the numeric settings go back to the model's
    /// recommendations.
    private func reset() {
        var reset = variant.recommendedSettings(physicalMemory: physicalMemory)
        reset.systemPrompt = draft.systemPrompt
        withAnimation(.easeOut(duration: 0.2)) {
            draft = reset
        }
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
