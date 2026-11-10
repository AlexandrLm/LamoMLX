import SwiftUI

/// Phase label and colors shared by the dashboard and settings.
struct ModelPhaseStyle {
    let label: String
    let fill: Color
    let text: Color
    let dot: Color
    /// Drives the pulsing presence dot next to the pill.
    let isActive: Bool

    init(phase: ChatModel.Phase, isGenerating: Bool) {
        switch phase {
        case .idle:
            label = String(localized: "Не загружена")
            fill = LAMColor.surfaceMuted
            text = LAMColor.textSecondary
            dot = LAMColor.textTertiary
            isActive = false
        case .downloading(let progress):
            label = String(
                localized:
                    "\(String(localized: "Скачивание")) \(progress.formatted(.percent.precision(.fractionLength(0))))"
            )
            fill = LAMColor.surfaceMuted
            text = LAMColor.textSecondary
            dot = LAMColor.accent
            isActive = true
        case .loading:
            label = String(localized: "Загрузка")
            fill = LAMColor.surfaceMuted
            text = LAMColor.textSecondary
            dot = LAMColor.accent
            isActive = true
        case .failed:
            label = String(localized: "Ошибка")
            fill = LAMColor.danger.opacity(0.12)
            text = LAMColor.danger
            dot = LAMColor.danger
            isActive = false
        case .ready:
            label = isGenerating
                ? String(localized: "Отвечает")
                : String(localized: "Готова")
            fill = isGenerating ? LAMColor.signal : LAMColor.surfaceMuted
            text = isGenerating ? LAMColor.onSignal : LAMColor.textSecondary
            dot = isGenerating ? LAMColor.onSignal : LAMColor.accent
            isActive = isGenerating
        }
    }
}

/// Compact status capsule used wherever the live model is shown.
struct ModelPhasePill: View {
    let style: ModelPhaseStyle

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(style.dot)
                .frame(width: 4, height: 4)

            Text(style.label)
                .font(.system(.caption2, design: .monospaced, weight: .medium))
                .tracking(0.8)
                .textCase(.uppercase)
                .lineLimit(1)
        }
        .foregroundStyle(style.text)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(style.fill, in: Capsule())
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
        .fixedSize(horizontal: true, vertical: false)
    }
}
