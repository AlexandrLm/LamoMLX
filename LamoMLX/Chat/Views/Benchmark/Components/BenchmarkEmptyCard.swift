import SwiftUI

/// Empty row shared by the benchmark model and results sections.
struct BenchmarkEmptyCard: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            LAMIconTile(systemName: icon, side: 36)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(message)
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lamPanel(cornerRadius: 12)
    }
}
