import SwiftUI

/// Compact model tile in the library grid. Identity, installed variants and
/// download state are visible before opening the family screen.
struct ModelFamilyTile: View {
    let family: ModelFamily
    let library: ModelLibrary
    let activeVariantID: String

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 10) {
                header

                Text(family.tagline)
                    .font(LAMFont.body(13))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                tags

                LAMDivider()

                footer
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(isActive ? LAMColor.accent.opacity(0.05) : Color.clear)
        }
        .contentShape(
            RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
                .strokeBorder(
                    isActive ? LAMColor.accent.opacity(0.55) : Color.clear,
                    lineWidth: 1.25
                )
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Blocks

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            LAMIconTile(systemName: family.icon, side: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(family.title)
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)

                Text(family.author)
                    .font(LAMFont.micro(9))
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            trailingBadge

            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(LAMColor.textTertiary)
                .frame(width: 24, height: 24)
                .background(LAMColor.surfaceMuted, in: Circle())
        }
    }

    @ViewBuilder
    private var trailingBadge: some View {
        if let activeVariant {
            LAMBadge(
                text: activeVariant.shortTitle,
                tint: LAMColor.textPrimary,
                fill: .tinted(LAMColor.accent),
                borderTint: LAMColor.accent.opacity(0.35),
                leading: .dot(LAMColor.accent),
                size: .compact
            )
        } else if downloadedCount > 0 {
            LAMBadge(
                text: "\(downloadedCount)/\(family.variants.count)",
                tint: LAMColor.textSecondary,
                fill: .solid(LAMColor.surfaceMuted),
                size: .compact
            )
        }
    }

    private var tags: some View {
        HStack(spacing: 5) {
            LAMTag(text: family.parameters)
            LAMTag(text: family.context)
            LAMTag(text: family.capability)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let progress = downloadProgress {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(String(localized: "Скачивается"))
                        .font(LAMFont.micro(9.5))
                        .foregroundStyle(LAMColor.textSecondary)

                    Spacer(minLength: 8)

                    Text(
                        progress,
                        format: .percent.precision(.fractionLength(0)))
                        .font(LAMFont.data(10))
                        .foregroundStyle(LAMColor.textSecondary)
                        .monospacedDigit()
                }

                LAMProgressBar(value: progress)
            }
        } else {
            HStack(spacing: 10) {
                LAMStatusCaption(text: statusText, isActive: isActive)

                Spacer(minLength: 8)

                variantDots
            }
        }
    }

    // MARK: - Variants

    private var variantDots: some View {
        HStack(spacing: 4) {
            ForEach(family.variants) { variant in
                variantDot(variant)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(
            String(localized: "Скачано \(downloadedCount) из \(family.variants.count) вариантов")
        )
    }

    private func variantDot(_ variant: ModelVariant) -> some View {
        let current = variant.id == activeVariantID
        let downloaded = library.isDownloaded(variant)
        let fill =
            current
            ? LAMColor.accent
            : (downloaded ? LAMColor.textTertiary : Color.clear)

        return Circle()
            .fill(fill)
            .overlay(
                Circle().strokeBorder(
                    current ? Color.clear : LAMColor.borderStrong,
                    lineWidth: 0.75
                )
            )
            .frame(width: 5, height: 5)
    }

    // MARK: - State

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
            return String(localized: "активна · \(activeVariant.shortTitle)")
        }
        if downloadedCount == 0 {
            return String(localized: "не скачана")
        }
        if downloadedCount == family.variants.count {
            return String(localized: "все варианты")
        }
        return String(localized: "скачано \(downloadedCount) из \(family.variants.count)")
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
