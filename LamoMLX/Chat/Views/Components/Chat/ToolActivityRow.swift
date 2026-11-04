import SwiftUI

/// A compact trace of a tool the model decided to use.
struct ToolActivityRow: View {
    let activity: ToolActivity

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: activity.symbolName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(activity.title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)

                if !activity.detail.isEmpty {
                    Text(activity.detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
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
            Color.secondary.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        switch activity.state {
        case .running:
            ProgressView()
                .controlSize(.mini)
        case .finished:
            Image(systemName: "checkmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
        }
    }
}
