import SwiftUI

/// Flat icon plate used at the head of cards. No gradients, no shadows.
struct LAMIconTile: View {
    let systemName: String
    var side: CGFloat = 38

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: side * 0.42, weight: .medium))
            .foregroundStyle(LAMColor.textPrimary)
            .frame(width: side, height: side)
            .background(
                RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
                    .fill(LAMColor.surfaceMuted)
            )
            .overlay(
                RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
                    .strokeBorder(LAMColor.border, lineWidth: 0.75)
            )
    }
}
