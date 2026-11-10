import SwiftUI

/// The fixed set of tasks every checkpoint runs. It never changes with the
/// selection, so it takes no inputs.
struct BenchmarkTestSection: View {
    var body: some View {
        InfoCard(
            title: String(localized: "Задания"),
            icon: "list.number",
            subtitle: String(localized: "\(BenchmarkSuite.cases.count) · одинаковы для всех"),
            footer:
                String(localized: "Suite \(BenchmarkSuite.version) · temperature 0, top-k 1, контекст \(ModelCatalog.defaultContextTokens / 1024)K. После заданий: прогрев, \(BenchmarkSuite.speedRuns) замера короткого ответа и \(BenchmarkSuite.longContextRuns) — на длинном контексте ~\(BenchmarkSuite.longContextCharacters) символов."),
            padding: 18,
            contentSpacing: nil
        ) {
            VStack(spacing: 0) {
                ForEach(Array(BenchmarkSuite.cases.enumerated()), id: \.element.id) {
                    index, testCase in
                    if index > 0 {
                        LAMDivider()
                            .padding(.vertical, 10)
                    }

                    caseRow(index: index, testCase: testCase)
                }
            }
        }
    }

    private func caseRow(index: Int, testCase: BenchmarkCase) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(String(format: "%02d", index + 1))
                .font(LAMFont.data(10))
                .foregroundStyle(LAMColor.textTertiary)
                .frame(width: 20, alignment: .leading)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(testCase.displayTitle)
                        .font(LAMFont.label(12.5))
                        .foregroundStyle(LAMColor.textPrimary)

                    Spacer(minLength: 8)

                    Text(testCase.category.title)
                        .font(LAMFont.micro(9))
                        .tracking(0.6)
                        .textCase(.uppercase)
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                }

                Text(testCase.prompt)
                    .font(LAMFont.body(12))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 4) {
                    Image(systemName: "checkmark.seal")
                        .font(.system(size: 8, weight: .medium))

                    Text(String(localized: "Проверка: \(testCase.check.expectedDescription)"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
            }
        }
    }
}
