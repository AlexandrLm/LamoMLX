import SwiftUI

struct BenchmarkResultRow: View {
    let result: BenchmarkResult

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.model.title)
                        .font(.body.weight(.medium))
                    Text("\(result.model.bits)-bit · \(result.model.approximateSize)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text("\(result.score)/\(result.caseCount)")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(
                        result.score == result.caseCount
                            ? Color.green : Color.secondary
                    )
            }

            HStack(spacing: 18) {
                metric(
                    icon: "speedometer",
                    value: result.tokensPerSecond.formatted(
                        .number.precision(.fractionLength(1))),
                    unit: "ток/с"
                )
                metric(
                    icon: "timer",
                    value: result.timeToFirstToken.formatted(
                        .number.precision(.fractionLength(1))),
                    unit: "TTFT, с"
                )
                metric(
                    icon: "arrow.down.circle",
                    value: result.loadSeconds.formatted(
                        .number.precision(.fractionLength(1))),
                    unit: "загрузка, с"
                )
            }

            HStack {
                Text("MLX память")
                Spacer(minLength: 8)
                Text(size(result.memoryBytes))
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let error = result.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    private func metric(icon: String, value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(value, systemImage: icon)
                .font(.caption.weight(.medium))
                .monospacedDigit()
            Text(unit)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func size(_ bytes: Int) -> String {
        guard bytes > 0 else { return "—" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: Int64(bytes))
    }
}
