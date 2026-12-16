import SwiftUI

/// Compact model tile in the library grid. Every piece of information appears
/// once: identity and active badge at the top, tagline in the middle, and
/// specs paired with variant dots at the bottom.
struct ModelFamilyTile: View {
    let family: ModelFamily
    let library: ModelLibrary
    let activeVariantID: String

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 8) {
                header

                Text(family.tagline)
                    .font(LAMFont.body(12.5))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)

                bottomRow
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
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
            // The publisher's avatar is the family's identity: it tells at a
            // glance who made the model and needs no per-model artwork.
            HFAvatarBadge(author: family.author, side: 34)

            VStack(alignment: .leading, spacing: 1) {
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
                .frame(width: 22, height: 22)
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

    @ViewBuilder
    private var bottomRow: some View {
        if let progress = downloadProgress {
            HStack(spacing: 8) {
                LAMProgressBar(value: progress)

                Text(
                    progress,
                    format: .percent.precision(.fractionLength(0))
                )
                .font(LAMFont.data(10))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
            }
            .padding(.top, 2)
        } else {
            HStack(spacing: 8) {
                Text("\(family.parameters) · \(family.context) · \(family.capability)")
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                variantDots
            }
            .padding(.top, 2)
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

    private var downloadProgress: Double? {
        for variant in family.variants {
            if case .downloading(let progress) = library.status(for: variant) {
                return progress
            }
        }
        return nil
    }
}
