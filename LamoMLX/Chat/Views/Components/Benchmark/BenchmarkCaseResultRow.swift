import SwiftUI

struct BenchmarkCaseResultRow: View {
    let result: BenchmarkCaseResult

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: result.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(result.passed ? Color.green : Color.red)

                Text(result.title)
                    .font(.caption.weight(.medium))

                Spacer(minLength: 6)

                Text("\(result.durationSeconds.formatted(.number.precision(.fractionLength(1)))) с")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Text(result.category.rawValue)
                if result.timeToFirstToken > 0 {
                    Text("TTFT \(result.timeToFirstToken.formatted(.number.precision(.fractionLength(1)))) с")
                }
                if result.tokensPerSecond > 0 {
                    Text("\(result.tokensPerSecond.formatted(.number.precision(.fractionLength(1)))) ток/с")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if !result.answer.isEmpty {
                Text(result.answer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }

            if let error = result.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }
}
