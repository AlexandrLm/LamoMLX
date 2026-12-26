import SwiftUI

/// The newest answer: while it is being written, and after that until the next.
struct MetricsAnswerCard: View {
    let answer: AnswerMetrics
    let isLive: Bool
    let stopReason: InferenceInfo.StopReason?

    var body: some View {
        InfoCard(
            title: isLive
                ? String(localized: "Отвечает сейчас") : String(localized: "Последний ответ"),
            icon: "text.bubble",
            subtitle: isLive || stopReason == .stop
                ? nil : stopReason.map { MetricsFormatter.stopReason($0) }
        ) {
            AnswerMetricsBreakdown(answer: answer)
        }
    }
}

/// Where the time of an answer went and what it produced. The metrics screen
/// shows it for the last answer, the chat for any of them.
struct AnswerMetricsBreakdown: View {
    let answer: AnswerMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Chats older than the metrics know only the number of tokens.
            if answer.totalSeconds > 0 {
                VStack(alignment: .leading, spacing: 12) {
                    MetricsDotFigure(text: MetricsFormatter.seconds(answer.totalSeconds))

                    LAMDotMeter(
                        segments: AnswerMetrics.Phase.allCases.map {
                            .init(
                                fraction: answer.seconds(in: $0) / answer.totalSeconds,
                                color: color(of: $0))
                        },
                        rows: 3,
                        label: String(localized: "Из чего сложилось время")
                    )
                    .accessibilityHidden(true)

                    LAMFlow(spacing: 8) {
                        ForEach(visiblePhases, id: \.self) {
                            MetricsLegend(
                                title: title(of: $0),
                                value: MetricsFormatter.seconds(answer.seconds(in: $0)),
                                color: color(of: $0))
                        }
                    }
                    .accessibilityElement(children: .combine)
                }

                LAMDivider()
            }

            SettingsFigures(items: figures)

            if !details.isEmpty {
                VStack(spacing: 8) {
                    ForEach(details, id: \.label) {
                        MetricRow(label: $0.label, value: $0.value)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Time

    private var visiblePhases: [AnswerMetrics.Phase] {
        AnswerMetrics.Phase.allCases.filter { answer.seconds(in: $0) >= 0.05 }
    }

    private func color(of phase: AnswerMetrics.Phase) -> Color {
        switch phase {
        case .reading: LAMColor.textTertiary
        case .reasoning: LAMColor.accent.opacity(0.45)
        case .writing: LAMColor.accent
        case .other: LAMColor.textPrimary.opacity(0.8)
        }
    }

    private func title(of phase: AnswerMetrics.Phase) -> String {
        switch phase {
        case .reading: String(localized: "Чтение")
        case .reasoning: String(localized: "Рассуждение")
        case .writing: String(localized: "Ответ")
        case .other:
            answer.steps > 1 ? String(localized: "Инструменты") : String(localized: "Подготовка")
        }
    }

    // MARK: - Figures

    private var figures: [SettingsFigures.Item] {
        let mark = answer.isEstimated ? "≈ " : ""
        var items: [SettingsFigures.Item] = []
        if let first = answer.firstOutputSeconds {
            items.append(
                .init(
                    label: String(localized: "Первое слово"),
                    value: MetricsFormatter.seconds(first)))
        }
        if answer.tokensPerSecond != nil {
            items.append(
                .init(
                    label: String(localized: "Токенов/с"),
                    value: mark + MetricsFormatter.speed(answer.tokensPerSecond)))
        }
        items.append(
            .init(
                label: String(localized: "Токенов"),
                value: mark + LAMFormat.decimal(answer.generatedTokens)))
        return items
    }

    private var details: [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        if answer.promptTokens > 0 {
            rows.append(
                (
                    String(localized: "Прочитано токенов"), LAMFormat.decimal(answer.promptTokens)
                ))
        }
        if let share = answer.cachedShare, share >= 0.005 {
            rows.append(
                (String(localized: "Взято из кэша"), LAMFormat.percent(share)))
        }
        if let speed = answer.promptTokensPerSecond {
            rows.append(
                (
                    String(localized: "Скорость чтения, ток/с"),
                    LAMFormat.decimal(Int(speed.rounded()))
                ))
        }
        if answer.steps > 1 {
            rows.append((String(localized: "Шагов модели"), LAMFormat.decimal(answer.steps)))
        }
        if let perPass = answer.draftTokensPerPass {
            rows.append(
                (
                    String(localized: "Ускоритель, токенов за проход"), LAMFormat.decimal(perPass)
                ))
        }
        return rows
    }
}

/// The speed under an answer. A press opens where its time went.
struct AnswerMetricsButton: View {
    let metrics: AnswerMetrics

    @State private var showsDetails = false

    var body: some View {
        if let caption {
            Button {
                showsDetails = true
            } label: {
                Text(caption)
                    .font(LAMFont.caption)
                    .monospacedDigit()
                    .foregroundStyle(LAMColor.textTertiary)
                    .padding(.horizontal, 6)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.lamText)
            .accessibilityHint(String(localized: "Показать, на что ушло время"))
            .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
                AnswerMetricsBreakdown(answer: metrics)
                    .padding(LAMSpace.card)
                    .frame(width: 330)
                    #if os(iOS)
                        .presentationCompactAdaptation(.popover)
                    #endif
            }
        }
    }

    private var caption: String? {
        guard let speed = metrics.tokensPerSecond else { return nil }
        let text = String(
            localized: "\(LAMFormat.decimal(speed)) ток/с · \(metrics.generatedTokens) токенов")
        return metrics.isEstimated ? "≈ \(text)" : text
    }
}
