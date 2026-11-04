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

    private var accent: Color { LAMColor.signal }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 14) {
                header

                Text(family.summary)
                    .font(LAMFont.body(13.5))
                    .foregroundStyle(LAMColor.textSecondary)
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

                LAMDivider()

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    CardSectionLabel(title: "Квантования")
                    Spacer(minLength: 8)
                    Text("\(downloadedCount) / \(family.variants.count)")
                        .font(LAMFont.micro())
                        .foregroundStyle(LAMColor.textTertiary)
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
            LAMIconTile(systemName: family.icon, side: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(family.title)
                    .font(LAMFont.label(15))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(family.tagline)
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
            }

            Spacer(minLength: 8)
        }
    }

    private var tags: some View {
        HStack(spacing: 6) {
            LAMTag(text: family.parameters)
            LAMTag(text: family.context)
            LAMTag(text: family.capability)
        }
    }

    private var huggingFaceLink: some View {
        Link(destination: family.hfURL) {
            HStack(spacing: 4) {
                Text("Hugging Face")
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
            }
            .font(LAMFont.micro(9.5))
            .tracking(0.6)
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay(
                Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Открыть карточку \(family.title) на Hugging Face")
        .accessibilityLabel("Открыть \(family.title) на Hugging Face")
    }
}
