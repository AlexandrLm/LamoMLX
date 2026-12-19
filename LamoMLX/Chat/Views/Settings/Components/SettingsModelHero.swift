import SwiftUI

/// Compact active-model card at the top of Settings: avatar, model title,
/// tagline, live phase pill and key spec tags. Tapping opens the model library.
struct SettingsModelHero: View {
    let model: ChatModel
    let library: ModelLibrary

    private var variant: ModelVariant { model.variant }
    private var family: ModelFamily? { ModelCatalog.family(for: variant) }
    private var phase: ModelPhaseStyle {
        ModelPhaseStyle(phase: model.phase, isGenerating: model.isGenerating)
    }

    var body: some View {
        CardSurface(cornerRadius: LAMRadius.card) {
            VStack(alignment: .leading, spacing: 10) {
                identity
                tags
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .contentShape(RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var identity: some View {
        HStack(alignment: .center, spacing: 12) {
            if let family {
                HFAvatarBadge(author: family.author, side: 40)
            } else {
                LAMIconTile(systemName: "cpu", side: 40)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 6) {
                    Text(variant.title)
                        .font(.system(.headline, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Spacer(minLength: 4)

                    ModelPhasePill(style: phase)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(LAMColor.textTertiary)
                }

                Text(family?.tagline ?? variant.note)
                    .font(.system(.footnote))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    private var tags: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { tagItems }
            VStack(alignment: .leading, spacing: 6) { tagItems }
        }
    }

    @ViewBuilder
    private var tagItems: some View {
        LAMTag(text: variant.shortTitle)
            .fixedSize()
        LAMTag(text: variant.approximateSize)
            .fixedSize()
        LAMTag(text: contextLabel)
            .fixedSize()
        LAMTag(
            text: variant.supportsImages
                ? String(localized: "изображения")
                : String(localized: "текст")
        )
        .fixedSize()
    }

    private var contextLabel: String {
        let tokens = model.settings.contextTokens
        return tokens >= 1_048_576 ? "1M" : "\(tokens / 1024)K"
    }
}
