import SwiftUI

/// Uppercase caption above a card title: a small status indicator, the label
/// and an optional trailing pill.
struct CardEyebrow<Leading: View, Trailing: View>: View {
    let label: String
    private let leading: Leading
    private let trailing: Trailing

    init(
        label: String,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.label = label
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                leading

                Text(label)
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            trailing
                .layoutPriority(1)
        }
    }
}
