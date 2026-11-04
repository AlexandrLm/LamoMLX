import SwiftUI

struct BenchmarkResultRow: View {
    let result: BenchmarkResult

    @State private var showsCases = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.model.title)
                        .font(LAMFont.label(13))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(
                        "\(result.model.shortTitle) · \(result.model.approximateSize) · suite \(result.suiteVersion)"
                    )
                    .font(LAMFont.micro(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                }

                Spacer(minLength: 8)

                Text("\(result.score)/\(result.caseCount)")
                    .font(.system(size: 15, weight: .medium, design: .monospaced))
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
                    icon: "arrow.down",
                    value: result.loadSeconds.formatted(
                        .number.precision(.fractionLength(1))),
                    unit: "загрузка, с"
                )
            }

            HStack {
                Text("MLX память")
                Spacer(minLength: 8)
                Text(size(result.memoryBytes))
                    .foregroundStyle(LAMColor.textPrimary)
            }
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textSecondary)

            if !result.caseResults.isEmpty {
                DisclosureGroup(isExpanded: $showsCases) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(result.caseResults) { caseResult in
                            BenchmarkCaseResultRow(result: caseResult)
                        }
                    }
                    .padding(.top, 5)
                } label: {
                    HStack {
                        Label("По заданиям", systemImage: "list.bullet")
                        Spacer(minLength: 8)
                        Text("\(result.score)/\(result.caseCount)")
                            .monospacedDigit()
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .font(LAMFont.micro(10))
                    .tracking(0.6)
                    .foregroundStyle(LAMColor.textSecondary)
                }
                .tint(LAMColor.textSecondary)
            }

            if let error = result.error {
                Label(error, systemImage: "exclamationmark")
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.warning)
            }
        }
        .padding(.vertical, 2)
    }

    private var scoreColor: Color {
        let ratio = Double(result.score) / Double(max(result.caseCount, 1))
        if ratio >= 0.5 { return LAMColor.textPrimary }
        return LAMColor.danger
    }

    private func metric(icon: String, value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(LAMColor.textTertiary)

                Text(value)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(LAMColor.textPrimary)
            }

            Text(unit)
                .font(LAMFont.mono(9))
                .foregroundStyle(LAMColor.textTertiary)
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
