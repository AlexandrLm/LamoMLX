import SwiftUI

/// A base model card: Hugging Face context, capabilities and every MLX
/// quantization the app can run.
struct ModelFamilyCard: View {
    let family: ModelFamily
    let library: ModelLibrary
    let selectedVariantID: String
    let canStartDownload: Bool
    let interactionEnabled: Bool
    let onSelect: (ModelVariant) -> Void
    let onDownload: (ModelVariant) -> Void
    let onDelete: (ModelVariant) -> Void

    private var downloadedCount: Int {
        family.variants.count { library.isDownloaded($0) }
    }

    private var accent: Color {
        family.supportsImages ? .purple : .accentColor
    }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 14) {
                header

                Text(family.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        tags
                        Spacer(minLength: 8)
                        huggingFaceLink
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        tags
                        huggingFaceLink
                    }
                }

                Divider()
                    .opacity(0.5)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    CardSectionLabel(title: "Квантования")
                    Spacer(minLength: 8)
                    Text("\(downloadedCount) из \(family.variants.count) скачано")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }

                VStack(spacing: 2) {
                    ForEach(family.variants) { variant in
                        ModelRow(
                            variant: variant,
                            state: library.status(for: variant),
                            isSelected: variant.id == selectedVariantID,
                            isSelectionEnabled: interactionEnabled
                                && library.isDownloaded(variant)
                                && variant.id != selectedVariantID,
                            canDelete: interactionEnabled
                                && library.hasCachedData(variant),
                            canDownload: canStartDownload,
                            accent: accent,
                            onSelect: { onSelect(variant) },
                            onDownload: { onDownload(variant) },
                            onDelete: { onDelete(variant) }
                        )
                    }
                }
            }
            .padding(16)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(0.24), accent.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                Image(systemName: family.icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 3) {
                Text(family.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(family.tagline)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
        }
    }

    private var tags: some View {
        HStack(spacing: 6) {
            ModelTag(text: family.parameters)
            ModelTag(text: family.context)
            ModelTag(text: family.capability)
        }
    }

    private var huggingFaceLink: some View {
        Link(destination: family.hfURL) {
            HStack(spacing: 4) {
                Text("Hugging Face")
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .bold))
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(accent.opacity(0.10), in: Capsule())
            .foregroundStyle(accent)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Открыть карточку \(family.title) на Hugging Face")
        .accessibilityLabel("Открыть \(family.title) на Hugging Face")
    }
}

private struct ModelTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .monospacedDigit()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: Capsule())
            .foregroundStyle(.secondary)
    }
}
