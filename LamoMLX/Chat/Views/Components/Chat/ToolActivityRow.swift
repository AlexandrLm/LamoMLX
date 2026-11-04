import SwiftUI

/// A compact trace of a tool the model decided to use.
struct ToolActivityRow: View {
    let activity: ToolActivity

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: activity.symbolName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 15)

            VStack(alignment: .leading, spacing: 1) {
                Text(activity.title)
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(LAMColor.textSecondary)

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
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        switch activity.state {
        case .running:
            LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5, active: true)
        case .finished:
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(LAMColor.textTertiary)
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(LAMColor.warning)
        }
    }
}
