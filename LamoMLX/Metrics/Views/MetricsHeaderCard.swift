import SwiftUI

/// The model and the board of its window: what the memory of the chat is
/// filled with and how much of it is left.
struct MetricsHeaderCard: View {
    let variant: ModelVariant
    let phase: ModelPhaseStyle
    let context: ContextUsage
    /// Messages the model remembers only as a summary.
    let summarizedCount: Int
    let thermalState: ProcessInfo.ThermalState
    let lowPowerMode: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            LAMAdaptiveStack {
                HFAvatarBadge(author: ModelCatalog.family(for: variant)?.author ?? "", side: 40)
                titleBlock
                Spacer(minLength: 8)
                ModelPhasePill(style: phase)
            }
            warnings
            contextBlock
        }
        .lamCard()
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(variant.title)
                .font(LAMFont.heading)
                .foregroundStyle(LAMColor.textPrimary)

            Text(origin)
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var origin: String {
        guard !variant.isSystem else {
            return [variant.approximateSize, SystemModel.versionName].compactMap(\.self)
                .joined(separator: " · ")
        }
        return String(
            localized:
                "\(MetricsFormatter.layers(variant.geometry.layerCount)) · \(ByteSizeFormatter.file(variant.weightsBytes)) весов"
        )
    }

    // MARK: - Warnings

    /// Heat and power saving earn a row only when they can explain a slower
    /// answer; ordinary readings stay in the device card.
    @ViewBuilder
    private var warnings: some View {
        if isHot || lowPowerMode {
            LAMFlow {
                if isHot {
                    LAMBadge(
                        text: MetricsFormatter.thermal(thermalState),
                        tint: thermalState == .critical ? LAMColor.danger : LAMColor.warning,
                        leading: .icon("thermometer.medium"), size: .regular)
                }
                if lowPowerMode {
                    LAMBadge(
                        text: String(localized: "Экономия"), tint: LAMColor.warning,
                        leading: .icon("bolt.slash"), size: .regular)
                }
            }
        }
    }

    private var isHot: Bool {
        thermalState == .serious || thermalState == .critical
    }

    // MARK: - Context

    private var contextBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            LAMAdaptiveStack(alignment: .bottom) {
                MetricsDotFigure(
                    text: MetricsFormatter.contextShare(context.fraction),
                    color: pressure == .critical ? LAMColor.danger : LAMColor.textPrimary)

                Spacer(minLength: 8)

                VStack(
                    alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2
                ) {
                    HStack(spacing: 4) {
                        if pressure == .critical {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(LAMColor.danger)
                                .accessibilityLabel(String(localized: "Почти заполнен"))
                        }
                        Text(String(localized: "Контекст"))
                            .foregroundStyle(LAMColor.textPrimary)
                    }
                    .font(LAMFont.label)

                    Text(tokensLine)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }

            LAMDotMeter(
                segments: ContextUsage.Layer.allCases.map {
                    .init(fraction: context.share(of: $0), color: color(of: $0))
                },
                rows: 6,
                label: String(localized: "Контекст")
            )
            .accessibilityHidden(true)

            LAMFlow(spacing: 8) {
                ForEach(ContextUsage.Layer.allCases.filter { context[$0] > 0 }, id: \.self) {
                    MetricsLegend(
                        title: title(of: $0), value: LAMFormat.decimal(context[$0]),
                        color: color(of: $0))
                }
                MetricsLegend(
                    title: String(localized: "Свободно"), value: LAMFormat.decimal(context.free),
                    color: LAMColor.borderStrong)
            }
            .accessibilityElement(children: .combine)

            if let note {
                Text(note)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var tokensLine: String {
        let used = LAMFormat.decimal(context.used)
        let limit = LAMFormat.decimal(context.limit)
        return context.isMeasured
            ? String(localized: "\(used) из \(limit) токенов")
            : String(localized: "≈ \(used) из \(limit) токенов")
    }

    /// What the number means for the person: how long this chat can go on.
    private var note: String? {
        if summarizedCount > 0 {
            return String(localized: "Модель помнит \(summarizedCount) сообщ. выше в пересказе")
        }
        guard let left = context.answersLeft, left <= 50 else { return nil }
        return left == 0
            ? String(localized: "Места почти нет: скоро модель перескажет себе начало чата")
            : String(
                localized: "Места хватит ещё примерно на \(left) ответов, потом модель перескажет себе начало чата"
            )
    }

    private var pressure: MetricsFormatter.Pressure {
        MetricsFormatter.pressure(context.fraction)
    }

    /// Grey is what the app adds, green is the conversation itself.
    private func color(of layer: ContextUsage.Layer) -> Color {
        switch layer {
        case .instructions: LAMColor.textTertiary.opacity(0.6)
        case .tools: LAMColor.textTertiary
        case .files: LAMColor.textPrimary.opacity(0.8)
        case .questions: pressure.tint.opacity(0.5)
        case .answers: pressure.tint
        }
    }

    private func title(of layer: ContextUsage.Layer) -> String {
        switch layer {
        case .instructions: String(localized: "Инструкции")
        case .tools: String(localized: "Инструменты")
        case .files: String(localized: "Файлы")
        case .questions: String(localized: "Вопросы")
        case .answers: String(localized: "Ответы")
        }
    }
}
