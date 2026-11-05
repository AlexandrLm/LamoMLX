import SwiftUI

struct BenchmarkResultRow: View {
    let result: BenchmarkResult

    @State private var showsCases = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            BenchmarkScoreMeter(passed: result.score, total: result.caseCount)
            categoryScores
            metricsGrid
            secondaryMetrics

            if !result.caseResults.isEmpty {
                casesDisclosure
            }

            if let error = result.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(result.model.title)
                    .font(LAMFont.label(13))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(
                    "\(result.model.shortTitle) · \(result.model.approximateSize) · suite \(result.suiteVersion)"
                )
                .font(LAMFont.micro(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

                Text(
                    "\(result.device.displayName) · \(result.createdAt.formatted(date: .abbreviated, time: .shortened))"
                )
                .font(LAMFont.micro(9))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(result.score)")
                        .font(.system(size: 20, weight: .semibold, design: .monospaced))
                        .foregroundStyle(scoreColor)

                    Text("/ \(result.caseCount)")
                        .font(LAMFont.mono(10))
                        .foregroundStyle(LAMColor.textTertiary)
                }
                .monospacedDigit()

                Text(String(localized: "заданий"))
                    .font(LAMFont.micro(8.5))
                    .tracking(0.6)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
            }
        }
    }

    // MARK: - Categories

    @ViewBuilder
    private var categoryScores: some View {
        let scores = result.stats.categoryScores
        if !scores.isEmpty {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 128), spacing: 6)],
                alignment: .leading,
                spacing: 6
            ) {
                ForEach(scores) { score in
                    HStack(spacing: 4) {
                        Text(score.category.title)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)

                        Spacer(minLength: 4)

                        Text("\(score.passed)/\(score.total)")
                            .monospacedDigit()
                            .foregroundStyle(
                                score.passed == score.total
                                    ? LAMColor.textPrimary : LAMColor.warning
                            )
                    }
                    .font(LAMFont.micro(9))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(LAMColor.surfaceMuted)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(LAMColor.border, lineWidth: 0.75)
                    )
                }
            }
        }
    }

    // MARK: - Metrics

    private var metricsGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 112), spacing: 8)],
            alignment: .leading,
            spacing: 8
        ) {
            statTile(
                icon: "speedometer",
                title: String(localized: "Decode"),
                value: value(result.stats.decodeTokensPerSecondMedian),
                unit: String(localized: "ток/с")
            )
            statTile(
                icon: "timer",
                title: "TTFT",
                value: value(result.stats.timeToFirstTokenMedian, digits: 2),
                unit: String(localized: "с")
            )
            statTile(
                icon: "timer.circle",
                title: "TTFT p90",
                value: value(result.stats.timeToFirstTokenP90, digits: 2),
                unit: String(localized: "с")
            )
            statTile(
                icon: "text.alignleft",
                title: String(localized: "Контекст"),
                value: value(result.stats.longContextTimeToFirstToken, digits: 2),
                unit: String(localized: "с TTFT")
            )
            statTile(
                icon: "arrow.down",
                title: String(localized: "Загрузка"),
                value: value(result.stats.loadSeconds),
                unit: String(localized: "с")
            )
            statTile(
                icon: "memorychip",
                title: "MLX",
                value: size(result.stats.peakMemoryBytes),
                unit: nil
            )
        }
    }

    private var secondaryMetrics: some View {
        HStack(spacing: 12) {
            if result.stats.decodeVariability > 0 {
                Label(
                    String(
                        localized:
                            "разброс \(result.stats.decodeVariability.formatted(.percent.precision(.fractionLength(0))))"
                    ),
                    systemImage: "waveform.path.ecg"
                )
            }

            if let energy = result.stats.energyJoules {
                Label(
                    String(localized: "\(energy.formatted(.number.precision(.fractionLength(1)))) Дж"),
                    systemImage: "bolt"
                )
            }

            if result.stats.longContextCharacters > 0 {
                Label(
                    String(localized: "контекст \(result.stats.longContextCharacters) символов"),
                    systemImage: "doc.text"
                )
            }

            Spacer(minLength: 0)
        }
        .font(LAMFont.micro(9))
        .foregroundStyle(LAMColor.textTertiary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func statTile(
        icon: String,
        title: String,
        value: String,
        unit: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 8.5, weight: .medium))

                Text(title)
                    .font(LAMFont.micro(8.5))
                    .tracking(0.6)
                    .textCase(.uppercase)
                    .lineLimit(1)
            }
            .foregroundStyle(LAMColor.textTertiary)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(LAMColor.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if let unit {
                    Text(unit)
                        .font(LAMFont.mono(8.5))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Cases

    private var casesDisclosure: some View {
        DisclosureGroup(isExpanded: $showsCases) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(result.caseResults) { caseResult in
                    BenchmarkCaseResultRow(result: caseResult)
                }
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 8) {
                Label(String(localized: "По заданиям"), systemImage: "list.bullet")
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

    // MARK: - Helpers

    private var scoreColor: Color {
        let ratio = Double(result.score) / Double(max(result.caseCount, 1))
        if ratio >= 0.5 { return LAMColor.textPrimary }
        return LAMColor.danger
    }

    private func value(_ number: Double, digits: Int = 1) -> String {
        guard number > 0 else { return "—" }
        return number.formatted(.number.precision(.fractionLength(digits)))
    }

    private func size(_ bytes: Int) -> String {
        guard bytes > 0 else { return "—" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: Int64(bytes))
    }
}

/// One capsule per case: filled for a pass, hairline for a miss. Reads like a
/// compact instrument and makes the score visible without reading the number.
private struct BenchmarkScoreMeter: View {
    let passed: Int
    let total: Int

    var body: some View {
        let segments = max(total, 1)

        HStack(spacing: 0) {
            ForEach(Array(0..<segments), id: \.self) { index in
                Circle()
                    .fill(
                        index < passed ? LAMColor.accent : LAMColor.border
                    )
                    .frame(width: 5, height: 5)

                if index < segments - 1 {
                    Spacer(minLength: 3)
                }
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
        .animation(.easeOut(duration: 0.3), value: passed)
        .accessibilityHidden(true)
    }
}
