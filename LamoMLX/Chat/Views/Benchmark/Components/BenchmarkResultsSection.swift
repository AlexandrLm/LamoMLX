import SwiftUI

/// Saved measurements for the current device, plus a shareable text summary.
struct BenchmarkResultsSection: View {
    let results: [BenchmarkResult]

    var body: some View {
        InfoCard(
            title: String(localized: "Результаты"),
            icon: "chart.bar",
            subtitle: results.isEmpty
                ? nil
                : String(localized: "\(results.count) моделей"),
            footer: results.isEmpty
                ? nil
                : String(localized: "Балл — пройденные задания. Decode не включает prefill, TTFT — медиана и p90 по \(BenchmarkSuite.speedRuns) замерам; разброс показывает троттлинг. Результаты привязаны к устройству и версии suite и сохраняются между запусками."),
            padding: 18,
            contentSpacing: nil
        ) {
            if results.isEmpty {
                emptyResults
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) {
                        index, result in
                        if index > 0 {
                            LAMDivider()
                                .padding(.vertical, 12)
                        }

                        BenchmarkResultRow(result: result)
                    }

                    LAMDivider()
                        .padding(.vertical, 12)

                    ShareLink(item: resultsText) {
                        Label(
                            String(localized: "Поделиться результатами"),
                            systemImage: "square.and.arrow.up"
                        )
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                }
            }
        }
    }

    private var emptyResults: some View {
        BenchmarkEmptyCard(
            icon: "chart.bar.xaxis",
            title: String(localized: "Пока нечего сравнивать"),
            message: String(localized: "Запустите тест, чтобы увидеть баллы, скорость и память по каждой модели.")
        )
    }

    // MARK: - Share text

    private var resultsText: String {
        let device = results.first?.device.displayName
            ?? BenchmarkDevice.current().displayName
        var lines = [
            String(
                format: String(localized: "Бенчмарк LamoMLX · suite %@ · %@"),
                BenchmarkSuite.version,
                device
            )
        ]
        for result in results {
            let stats = result.stats
            let decode = LAMFormat.decimal(stats.decodeTokensPerSecondMedian)
            let decodeP90 = LAMFormat.decimal(stats.decodeTokensPerSecondP90)
            let ttft = LAMFormat.decimal(stats.timeToFirstTokenMedian, digits: 2)
            let ttftP90 = LAMFormat.decimal(stats.timeToFirstTokenP90, digits: 2)
            lines.append(
                String(
                    format: String(
                        localized:
                            "%@: %lld/%lld · Decode %@ ток/с (p90 %@) · TTFT %@ с (p90 %@)"
                    ),
                    result.model.title,
                    Int64(result.score),
                    Int64(result.caseCount),
                    decode,
                    decodeP90,
                    ttft,
                    ttftP90
                )
            )
            lines.append(
                String(
                    format: String(
                        localized:
                            "  %@: TTFT %@ с, Decode %@ ток/с · память %@ · загрузка %@ с"
                    ),
                    String(localized: "Длинный контекст"),
                    LAMFormat.decimal(stats.longContextTimeToFirstToken, digits: 2),
                    LAMFormat.decimal(stats.longContextDecodeTokensPerSecond),
                    MetricsFormatter.bytes(stats.peakMemoryBytes),
                    LAMFormat.decimal(stats.loadSeconds)
                )
            )
            if let energy = stats.energyJoules {
                lines.append(
                    String(
                        format:                     String(localized: "  энергия %@ Дж · разброс %@"),
                    LAMFormat.decimal(energy),
                    LAMFormat.percent(stats.decodeVariability)
                    )
                )
            }
            for category in stats.categoryScores {
                lines.append(
                    "  \(category.category.title): \(category.passed)/\(category.total)"
                )
            }
            if let error = result.error {
                lines.append(String(localized: "  ошибка: \(error)"))
            }
        }
        return lines.joined(separator: "\n")
    }
}
