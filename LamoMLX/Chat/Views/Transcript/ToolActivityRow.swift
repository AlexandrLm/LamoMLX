import SwiftUI

/// A compact trace of a tool the model decided to use.
///
/// Continues the look of `ReasoningBlock`: the same soft card, but with an
/// icon tile coloured by state: running (accent), done, failed (warning).
struct ToolActivityRow: View {
    let activity: ToolActivity

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
    }

    private var isRunning: Bool {
        if case .running = activity.state { return true }
        return false
    }

    private var isFailed: Bool {
        if case .failed = activity.state { return true }
        return false
    }

    // MARK: - Body

    var body: some View {
        HStack(spacing: 10) {
            iconTile

            VStack(alignment: .leading, spacing: 2) {
                Text(activity.title)
                    .font(LAMFont.label)
                    .foregroundStyle(isFailed ? LAMColor.textPrimary : LAMColor.textSecondary)
                    .lineLimit(1)
                    .shimmering(active: isRunning)

                if !activity.detail.isEmpty {
                    Text(activity.detail)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 6)

            status
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .lamSurface(shape, fill: LAMColor.surfaceMuted, border: borderColor)
        .lamAnimation(LAMMotion.move, value: isRunning)
        .lamAnimation(LAMMotion.move, value: isFailed)
        .sensoryFeedback(trigger: activity.state) { _, new in
            switch new {
            case .finished: .success
            case .failed: .error
            default: nil
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(stateLabel)
    }

    // MARK: - Parts

    /// The tool icon in a small tile, coloured by state.
    private var iconTile: some View {
        LAMIconTile(systemName: activity.symbolName, side: 28, tint: tint)
            .symbolEffect(.pulse, isActive: isRunning && !reduceMotion)
    }

    @ViewBuilder
    private var status: some View {
        switch activity.state {
        case .running:
            LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5, active: true)
                .transition(.opacity)
        case .finished:
            Image(systemName: "checkmark")
                .font(LAMFont.icon(.small, .bold))
                .foregroundStyle(LAMColor.textSecondary)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        case .failed:
            Image(systemName: "exclamationmark")
                .font(LAMFont.icon(.small, .bold))
                .foregroundStyle(LAMColor.warning)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
    }

    // MARK: - Colors

    private var tint: Color {
        if isRunning { return LAMColor.accent }
        if isFailed { return LAMColor.warning }
        return LAMColor.textSecondary
    }

    private var borderColor: Color {
        isRunning || isFailed ? LAMColor.wash(tint, 0.3) : LAMColor.border
    }

    private var stateLabel: String {
        if isRunning { return String(localized: "выполняется") }
        if isFailed { return String(localized: "ошибка") }
        return String(localized: "готово")
    }
}
