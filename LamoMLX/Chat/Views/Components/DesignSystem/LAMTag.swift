import SwiftUI

/// Outlined technical tag. Used for model facts and capability labels.
struct LAMTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(LAMFont.micro(10))
            .tracking(0.7)
            .textCase(.uppercase)
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay(
                Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75)
            )
    }
}
