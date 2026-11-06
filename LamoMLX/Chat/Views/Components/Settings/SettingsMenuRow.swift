import SwiftUI

/// One entry in the settings index: icon, title, short state line and a
/// chevron. The row itself carries no background so cards stay in charge.
struct SettingsMenuRow: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 10) {
            LAMIconTile(systemName: icon, side: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.subheadline, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(subtitle)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(LAMColor.textTertiary)
                .frame(width: 24, height: 24)
                .background(LAMColor.surfaceMuted, in: Circle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}
