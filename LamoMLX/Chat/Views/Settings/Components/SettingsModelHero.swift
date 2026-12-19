import SwiftUI

/// Active model at the top of Settings, drawn without a card: the publisher
/// avatar, family name with its precision chip, and one technical line with
/// the live phase, size, context window and modality. It sits on a fading dot
/// field, so the brand texture frames it instead of a border. Tapping opens
/// the model library.
struct SettingsModelHero: View {
    let model: ChatModel
    let library: ModelLibrary

    private var variant: ModelVariant { model.variant }
    private var family: ModelFamily? { ModelCatalog.family(for: variant) }
    private var phase: ModelPhaseStyle {
        ModelPhaseStyle(phase: model.phase, isGenerating: model.isGenerating)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            avatar

            VStack(alignment: .leading, spacing: 7) {
                titleLine
                statusLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LAMColor.textTertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 22)
        .background { SettingsDotBackdrop() }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Parts

    @ViewBuilder
    private var avatar: some View {
        if let family {
            HFAvatarBadge(author: family.author, side: 54)
        } else {
            LAMIconTile(systemName: "cpu", side: 54)
        }
    }

    private var titleLine: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(family?.title ?? variant.title)
                .font(.system(.title3, weight: .semibold))
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(variant.shortTitle)
                .font(LAMFont.mono(11))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .overlay(Capsule().strokeBorder(LAMColor.borderStrong, lineWidth: 0.75))
                .fixedSize()
        }
    }

    /// Phase first, then the facts that decide whether this model fits the
    /// task: weights, window and what it can read.
    private var statusLine: some View {
        HStack(spacing: 7) {
            // While answering, the phase style draws a black dot meant for a
            // signal-filled pill; here there is no fill, so it stays green.
            LAMSignalDot(
                color: model.isGenerating ? LAMColor.accent : phase.dot,
                diameter: 6,
                pulses: phase.isActive
            )

            Text(phase.label)
                .foregroundStyle(LAMColor.textPrimary)

            ForEach(facts, id: \.self) { fact in
                separator
                Text(fact)
            }
        }
        .font(LAMFont.micro(11))
        .tracking(0.8)
        .textCase(.uppercase)
        .foregroundStyle(LAMColor.textSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private var separator: some View {
        Circle()
            .fill(LAMColor.textTertiary)
            .frame(width: 2, height: 2)
    }

    private var facts: [String] {
        [
            variant.approximateSize.replacingOccurrences(of: "≈ ", with: ""),
            contextLabel,
            variant.supportsImages
                ? String(localized: "изображения")
                : String(localized: "текст"),
        ]
    }

    private var contextLabel: String {
        let tokens = model.settings.contextTokens
        return tokens >= 1_048_576 ? "1M" : "\(tokens / 1024)K"
    }
}

/// The dotted field behind the model header: dense, quiet dots that are
/// strongest around the avatar and dissolve toward the trailing edge and the
/// bottom, so the header blends into the page instead of ending on a line.
struct SettingsDotBackdrop: View {
    var body: some View {
        GeometryReader { proxy in
            LAMDotGrid(spacing: 7, dotDiameter: 1.3)
                .fill(LAMColor.borderStrong)
                .mask {
                    RadialGradient(
                        colors: [.black, .black.opacity(0.6), .clear],
                        center: UnitPoint(x: 0.12, y: 0.5),
                        startRadius: 0,
                        endRadius: max(proxy.size.width * 0.85, 1)
                    )
                }
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.18),
                            .init(color: .black, location: 0.78),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
