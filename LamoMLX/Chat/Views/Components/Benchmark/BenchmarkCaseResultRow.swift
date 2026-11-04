import SwiftUI

struct BenchmarkCaseResultRow: View {
    let result: BenchmarkCaseResult

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: result.passed ? "checkmark" : "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(
                        result.passed ? LAMColor.textPrimary : LAMColor.danger
                    )

                Text(result.title)
                    .font(LAMFont.label(11.5))
                    .foregroundStyle(LAMColor.textPrimary)

                Spacer(minLength: 6)

                Text("\(result.durationSeconds.formatted(.number.precision(.fractionLength(1)))) с")
                    .font(LAMFont.micro(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
            }

            HStack(spacing: 8) {
                Text(result.category.rawValue.uppercased())
                if result.timeToFirstToken > 0 {
                    Text("TTFT \(result.timeToFirstToken.formatted(.number.precision(.fractionLength(1)))) с")
                }
                if result.tokensPerSecond > 0 {
                    Text("\(result.tokensPerSecond.formatted(.number.precision(.fractionLength(1)))) ток/с")
                }
            }
            .font(LAMFont.micro(9))
            .foregroundStyle(LAMColor.textTertiary)

            if !result.answer.isEmpty {
                Text(result.answer)
                    .font(LAMFont.body(11.5))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }

            if let error = result.error {
                Label(error, systemImage: "exclamationmark")
                    .font(LAMFont.mono(9))
                    .foregroundStyle(LAMColor.warning)
            }
        }
        .padding(.vertical, 2)
    }
}
