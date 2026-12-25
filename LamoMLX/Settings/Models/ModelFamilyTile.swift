import SwiftUI

/// Compact model tile in the library grid. Every piece of information appears
/// once: identity and active badge at the top, tagline in the middle, and
/// specs paired with variant dots at the bottom.
struct ModelFamilyTile: View {
    let family: ModelFamily
    let library: ModelLibrary
    let activeVariantID: String

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 8) {
                header

                Text(family.tagline)
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)

                bottomRow
            }
            .padding(LAMSpace.card)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .contentShape(
            RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Blocks

    private var header: some View {
        LAMAdaptiveStack {
            identity
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            HStack(spacing: 12) {
                trailingBadge
                LAMDisclosureIndicator()
            }
        }
    }

    private var identity: some View {
        HStack(spacing: 12) {
            // The publisher's avatar is the family's identity: it tells at a
            // glance who made the model and needs no per-model artwork.
            HFAvatarBadge(author: family.author, side: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text(family.title)
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)

                Text(family.author)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var trailingBadge: some View {
        if let activeVariant {
            LAMBadge.active(String(localized: "Активна · \(activeVariant.shortTitle)"))
        } else if downloadedCount > 0 {
            LAMBadge.count("\(downloadedCount)/\(family.variants.count)")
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
                .font(LAMFont.badge)
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
            }
            .padding(.top, 2)
        } else {
            HStack(spacing: 8) {
                Text("\(family.parameters) · \(family.context) · \(family.capability)")
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)

                Spacer(minLength: 8)

                if downloadedCount > 0 { variantDots }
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
                    lineWidth: LAMStroke.hairline
                )
            )
            .frame(width: 5, height: 5)
    }

    // MARK: - State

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
