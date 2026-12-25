import SwiftUI

/// Everything the model did before it answered, in one card.
///
/// An agent makes a dozen steps; a card for each would push the answer off the
/// screen. The header shows the step in progress, then the total, and a dot
/// lights up on the panel for every step. The list opens on a tap.
struct AnswerSteps: View {
    let activities: [ToolActivity]
    let isExpanded: Bool
    var onToggle: () -> Void = {}

    private let shape = RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)

    private var current: ToolActivity? { activities.last { $0.state == .running } }

    /// One finished step says everything in its own header.
    private var single: ToolActivity? { activities.count == 1 ? activities.first : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if single == nil {
                Button {
                    withLAMAnimation(LAMMotion.move, onToggle)
                } label: {
                    header.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(
                    isExpanded ? String(localized: "Скрыть шаги") : String(localized: "Показать шаги"))
            } else {
                header
            }

            if isExpanded, single == nil {
                AnswerStepList(activities: activities)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .lamSurface(shape, fill: LAMColor.surfaceMuted)
        .clipShape(shape)
        .lamAnimation(LAMMotion.fade, value: current?.id)
        .sensoryFeedback(.selection, trigger: isExpanded)
    }

    private var header: some View {
        HStack(spacing: 12) {
            LAMDotPanel(content: .steps(activities.map(\.dot)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LAMFont.label)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .shimmering(active: current != nil)

                if !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(LAMFont.caption)
                        .foregroundStyle(
                            single?.state == .failed ? LAMColor.warning : LAMColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 6)

            if single == nil {
                LAMDisclosureIndicator(isExpanded: isExpanded)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        (current ?? single)?.title ?? String(localized: "Шагов: \(activities.count)")
    }

    private var subtitle: String {
        if let step = current ?? single {
            return [step.detail, step.note ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        var seen = Set<String>()
        return activities.map(\.detail)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .joined(separator: ", ")
    }
}

/// The steps one under another, strung on a dotted line.
struct AnswerStepList: View {
    let activities: [ToolActivity]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(activities) { activity in
                row(activity, isLast: activity.id == activities.last?.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ activity: ToolActivity, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(tint(activity))
                .frame(width: 7, height: 7)
                .padding(.top, 6)
                .frame(width: 22)
                .background(alignment: .top) {
                    if !isLast {
                        DottedRail()
                            .fill(LAMColor.textTertiary.opacity(0.6))
                            .frame(width: 2)
                            .padding(.top, 18)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        name(activity)
                        detail(activity)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        name(activity)
                        detail(activity)
                    }
                }

                if let note = activity.note {
                    Text(note)
                        .font(LAMFont.caption)
                        .foregroundStyle(
                            activity.state == .failed ? LAMColor.warning : LAMColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, isLast ? 0 : 10)

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(state(activity))
    }

    private func name(_ activity: ToolActivity) -> some View {
        Text(activity.title)
            .font(LAMFont.note)
            .foregroundStyle(LAMColor.textPrimary)
            .lineLimit(1)
    }

    @ViewBuilder
    private func detail(_ activity: ToolActivity) -> some View {
        if !activity.detail.isEmpty {
            Text(verbatim: activity.detail)
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func tint(_ activity: ToolActivity) -> Color {
        switch activity.state {
        case .failed: LAMColor.warning
        case .running, .finished: LAMColor.accent
        }
    }

    private func state(_ activity: ToolActivity) -> String {
        switch activity.state {
        case .running: String(localized: "выполняется")
        case .failed: String(localized: "ошибка")
        case .finished: String(localized: "готово")
        }
    }
}

/// Dots down the middle of the rectangle.
nonisolated private struct DottedRail: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var y = rect.minY
        while y + rect.width <= rect.maxY {
            path.addEllipse(in: CGRect(x: rect.minX, y: y, width: rect.width, height: rect.width))
            y += rect.width * 2.5
        }
        return path
    }
}

extension ToolActivity {
    fileprivate var dot: LAMDotPanel.Dot {
        switch state {
        case .running: .active
        case .finished: .done
        case .failed: .failed
        }
    }
}
