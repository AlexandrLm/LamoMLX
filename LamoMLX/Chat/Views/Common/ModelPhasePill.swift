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
            let percent = progress.formatted(.percent.precision(.fractionLength(0)))
            label = String(localized: "Скачивание \(percent)")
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
        LAMBadge(
            text: style.label,
            tint: style.text,
            fill: .solid(style.fill),
            leading: .dot(style.dot),
            tracking: 0.8
        )
    }
}
