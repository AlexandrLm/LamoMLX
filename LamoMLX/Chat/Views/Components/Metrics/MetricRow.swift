import SwiftUI

struct MetricRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label)
                .font(LAMFont.body(13))
                .foregroundStyle(LAMColor.textSecondary)

            Spacer(minLength: 0)

            Text(value)
                .font(LAMFont.data(12))
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
