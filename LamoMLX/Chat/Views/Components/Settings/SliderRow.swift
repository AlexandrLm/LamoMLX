import SwiftUI

struct SliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(LAMFont.body(13))
                    .foregroundStyle(LAMColor.textPrimary)

                Spacer(minLength: 8)

                Text(valueText)
                    .font(LAMFont.data(11.5))
                    .foregroundStyle(LAMColor.textSecondary)
            }

            Slider(value: $value, in: range, step: step)
                .tint(LAMColor.signal)
        }
        .padding(.vertical, 1)
    }
}
