import SwiftUI

/// The first thing on the settings index: what is loaded, how it is configured
/// and a direct route into the model library.
struct SettingsModelHero: View {
    let model: ChatModel
    let library: ModelLibrary

    private var variant: ModelVariant { model.variant }
    private var family: ModelFamily? { ModelCatalog.family(for: variant) }
    private var phase: ModelPhaseStyle {
        ModelPhaseStyle(phase: model.phase, isGenerating: model.isGenerating)
    }

    var body: some View {
        CardSurface(cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 12) {
                eyebrow
                identity
                tags
                LAMDivider()
                footer
            }
            .padding(16)
        }
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var eyebrow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                LAMSignalDot(diameter: 5, pulses: phase.isActive)

                Text(String(localized: "Текущая модель"))
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            ModelPhasePill(style: phase)
                .layoutPriority(1)
        }
    }

    private var identity: some View {
        HStack(alignment: .top, spacing: 12) {
            LAMIconTile(
                systemName: variant.supportsImages ? "photo.on.rectangle.angled" : "cpu",
                side: 44
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(variant.title)
                    .font(.system(.title3, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)

                Text(family?.tagline ?? variant.note)
                    .font(.system(.footnote))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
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
        LAMTag(text: "\(model.settings.contextTokens / 1024)K")
            .fixedSize()
        LAMTag(
            text: variant.supportsImages
                ? String(localized: "изображения")
                : String(localized: "текст")
        )
        .fixedSize()
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Скачано \(downloadedCount) из \(ModelCatalog.variants.count)"))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textSecondary)

                Text(variant.note)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Text(String(localized: "Управлять"))
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(LAMColor.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
        }
    }

    private var downloadedCount: Int {
        ModelCatalog.variants.count { library.isDownloaded($0) }
    }
}
