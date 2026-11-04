import SwiftUI

/// Compact model tile in the library grid. Tapping opens the full model card
/// with the download files.
struct ModelFamilyTile: View {
    let family: ModelFamily
    let library: ModelLibrary
    let activeVariantID: String

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    LAMIconTile(systemName: family.icon, side: 42)

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(LAMColor.textTertiary)
                        .padding(.top, 4)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(family.title)
                        .font(.system(.headline))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(family.tagline)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 6) {
                    LAMTag(text: family.parameters)
                    LAMTag(text: family.context)
                    LAMTag(text: family.capability)
                }

                Spacer(minLength: 0)

                LAMDivider()

                footer
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 196, alignment: .topLeading)
        }
        .contentShape(
            RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
                .strokeBorder(
                    isActive ? LAMColor.signal.opacity(0.5) : Color.clear,
                    lineWidth: 1
                )
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var footer: some View {
        if let progress = downloadProgress {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text("Скачивается")
                        .font(LAMFont.micro(9.5))
                        .foregroundStyle(LAMColor.textSecondary)

                    Spacer(minLength: 8)

                    Text("\(Int(progress * 100))%")
                        .font(LAMFont.data(10))
                        .foregroundStyle(LAMColor.textSecondary)
                }

                LAMProgressBar(value: progress)
            }
        } else {
            LAMStatusCaption(text: statusText, isActive: isActive)
        }
    }

    private var isActive: Bool {
        family.variants.contains { $0.id == activeVariantID }
    }

    private var activeVariant: ModelVariant? {
        family.variants.first { $0.id == activeVariantID }
    }

    private var downloadedCount: Int {
        family.variants.count { library.isDownloaded($0) }
    }

    private var statusText: String {
        if let activeVariant {
            return "активна · \(activeVariant.shortTitle)"
        }
        return "скачано \(downloadedCount) из \(family.variants.count)"
    }

    private var downloadProgress: Double? {
        for variant in family.variants {
            if case .downloading(let progress) = library.status(for: variant) {
                return progress
            }
        }
        return nil
    }
}
