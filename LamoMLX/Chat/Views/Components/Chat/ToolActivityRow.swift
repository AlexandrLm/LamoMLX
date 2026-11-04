import SwiftUI

/// Компактный след инструмента, который решила использовать модель.
///
/// Визуально продолжает `ReasoningBlock`: та же мягкая карточка, но с иконкой
/// в плитке и цветом состояния — идёт работа (signal), готово, ошибка (warning).
struct ToolActivityRow: View {
    let activity: ToolActivity

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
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
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(isFailed ? LAMColor.textPrimary : LAMColor.textSecondary)
                    .lineLimit(1)
                    .shimmering(active: isRunning && !reduceMotion)

                if !activity.detail.isEmpty {
                    Text(activity.detail)
                        .font(LAMFont.mono(9.5))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 6)

            status
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(shape.fill(LAMColor.surfaceMuted.opacity(0.45)))
        .overlay(shape.strokeBorder(borderColor, lineWidth: 0.75))
        .animation(.snappy(duration: 0.25), value: isRunning)
        .animation(.snappy(duration: 0.25), value: isFailed)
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

    /// Иконка инструмента в маленькой плитке, окрашенной по состоянию.
    private var iconTile: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(tileColor)
            .frame(width: 26, height: 26)
            .overlay {
                Image(systemName: activity.symbolName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(iconColor)
                    .symbolEffect(.pulse, isActive: isRunning && !reduceMotion)
            }
    }

    @ViewBuilder
    private var status: some View {
        switch activity.state {
        case .running:
            LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5, active: true)
                .transition(.opacity)
        case .finished:
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 18, height: 18)
                .background(Circle().fill(LAMColor.border.opacity(0.5)))
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(LAMColor.warning)
                .frame(width: 18, height: 18)
                .background(Circle().fill(LAMColor.warning.opacity(0.16)))
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
    }

    // MARK: - Colors

    private var tileColor: Color {
        if isRunning { return LAMColor.signal.opacity(0.14) }
        if isFailed { return LAMColor.warning.opacity(0.14) }
        return LAMColor.border.opacity(0.45)
    }

    private var iconColor: Color {
        if isRunning { return LAMColor.signal }
        if isFailed { return LAMColor.warning }
        return LAMColor.textSecondary
    }

    private var borderColor: Color {
        if isRunning { return LAMColor.signal.opacity(0.3) }
        if isFailed { return LAMColor.warning.opacity(0.4) }
        return LAMColor.border.opacity(0.7)
    }

    private var stateLabel: String {
        if isRunning { return "выполняется" }
        if isFailed { return "ошибка" }
        return "готово"
    }
}

// MARK: - Shimmer

private extension View {
    /// Бегущий блик по тексту: приглушает всё, кроме движущегося светлого пятна.
    @ViewBuilder
    func shimmering(active: Bool) -> some View {
        if active {
            mask {
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let p = (t.truncatingRemainder(dividingBy: 1.6) / 1.6) * 2.0 - 0.5

                    LinearGradient(
                        colors: [.black.opacity(0.4), .black, .black.opacity(0.4)],
                        startPoint: UnitPoint(x: p - 0.35, y: 0.5),
                        endPoint: UnitPoint(x: p + 0.35, y: 0.5)
                    )
                }
            }
        } else {
            self
        }
    }
}