import SwiftUI

/// A model in the library: who made it and how large it is, what it is for, what
/// it can do and how much of it is on the device. The size in dots repeats the
/// state in color: green in use, black downloaded, grey not yet.
struct ModelFamilyTile: View {
    let family: ModelFamily
    let library: ModelLibrary
    let activeVariantID: String

    @Environment(\.dynamicTypeSize) private var typeSize

    private let shape = RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ModelFamilyLockup(family: family, detail: origin, presence: presence)

            Text(family.tagline)
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.9)

            bottomRow
        }
        .padding(LAMSpace.card)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .lamSurface(
            shape,
            fill: LAMColor.surface,
            border: activeVariant == nil ? LAMColor.border : LAMColor.accent,
            borderWidth: activeVariant == nil ? LAMStroke.hairline : LAMStroke.selected
        )
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Blocks

    /// The name of the system model is already its author.
    private var origin: String {
        family.isSystem ? "Apple Intelligence" : family.author
    }

    @ViewBuilder
    private var bottomRow: some View {
        if let progress = downloadProgress {
            HStack(spacing: 8) {
                LAMProgressBar(value: progress)

                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(LAMFont.data)
                    .foregroundStyle(LAMColor.textPrimary)
                    .contentTransition(.numericText())
            }
            .frame(minHeight: 22)
        } else {
            LAMAdaptiveStack(spacing: 6) {
                HStack(spacing: 6) {
                    if !family.context.isEmpty {
                        LAMBadge(text: family.context, size: .regular)
                    }
                    // The words of the filters above the list.
                    if family.supportsImages {
                        LAMBadge(
                            text: String(localized: "Зрение"), leading: .icon("eye"),
                            size: .regular)
                    } else {
                        LAMBadge(text: String(localized: "Текст"), size: .regular)
                    }
                }

                if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }

                state
            }
            .frame(minHeight: 22)
        }
    }

    @ViewBuilder
    private var state: some View {
        if family.isSystem {
            if activeVariant != nil, SystemModel.isAvailable {
                LAMBadge.active(String(localized: "Активна"))
            } else if SystemModel.isAvailable, !SystemModel.speaksInterfaceLanguage {
                stateLabel(String(localized: "Нет вашего языка"), icon: "character.bubble")
            } else {
                stateLabel(
                    SystemModel.state.label,
                    icon: SystemModel.isAvailable ? "checkmark" : "exclamationmark.circle")
            }
        } else if let activeVariant {
            LAMBadge.active(String(localized: "Активна · \(activeVariant.shortTitle)"))
        } else if !downloaded.isEmpty {
            stateLabel(downloadedSummary, icon: "checkmark")
        } else if let size = suggestedVariant?.weightsBytes {
            stateLabel(ByteSizeFormatter.file(size), icon: "arrow.down")
        }
    }

    private func stateLabel(_ text: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(LAMFont.icon(.small, .semibold))
                .accessibilityHidden(true)
            Text(text)
                .font(LAMFont.caption)
                .monospacedDigit()
        }
        .foregroundStyle(LAMColor.textSecondary)
        .lineLimit(1)
    }

    // MARK: - State

    private var activeVariant: ModelVariant? {
        family.variants.first { $0.id == activeVariantID }
    }

    private var downloaded: [ModelVariant] {
        family.variants.filter { library.isDownloaded($0) }
    }

    /// The precision while there is one, the number of them after that.
    private var downloadedSummary: String {
        let downloaded = downloaded
        if downloaded.count == 1, let variant = downloaded.first { return variant.shortTitle }
        return String(localized: "\(downloaded.count) из \(family.variants.count)")
    }

    private var suggestedVariant: ModelVariant? {
        family.variants.first(where: \.isRecommended) ?? family.variants.first
    }

    private var presence: ModelFamilyLockup.Presence {
        if activeVariant != nil { return .inUse }
        return downloaded.isEmpty ? .available : .downloaded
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
