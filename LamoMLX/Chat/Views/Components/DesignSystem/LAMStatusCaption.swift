import SwiftUI

/// Uppercase monospaced status with a presence dot.
struct LAMStatusCaption: View {
    let text: String
    var isActive = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isActive ? LAMColor.accent : LAMColor.textTertiary)
                .frame(width: 4, height: 4)

            Text(text)
                .font(LAMFont.micro())
                .tracking(1.1)
                .textCase(.uppercase)
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
        }
    }
}
