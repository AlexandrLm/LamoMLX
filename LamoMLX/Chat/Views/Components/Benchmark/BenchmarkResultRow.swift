import SwiftUI

struct BenchmarkResultRow: View {
    let result: BenchmarkResult

    @State private var showsCases = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.model.title)
                        .font(.body.weight(.medium))
                    Text(
                        "\(result.model.shortTitle) · \(result.model.approximateSize) · suite \(result.suiteVersion)"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text("\(result.score)/\(result.caseCount)")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(scoreColor)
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

            if !result.caseResults.isEmpty {
                DisclosureGroup(isExpanded: $showsCases) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(result.caseResults) { caseResult in
                            BenchmarkCaseResultRow(result: caseResult)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    HStack {
                        Label("По заданиям", systemImage: "list.bullet.rectangle")
                        Spacer(minLength: 8)
                        Text("\(result.score)/\(result.caseCount)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.medium))
                }
                .tint(.secondary)
            }

            if let error = result.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    private var scoreColor: Color {
        let ratio = Double(result.score) / Double(max(result.caseCount, 1))
        if ratio >= 0.8 { return .green }
        if ratio >= 0.5 { return .orange }
        return .red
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
