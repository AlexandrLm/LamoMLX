import SwiftUI

struct BenchmarkCaseResultRow: View {
    let result: BenchmarkCaseResult

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            statusBadge

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(result.displayTitle)
                        .font(LAMFont.label(11.5))
                        .foregroundStyle(LAMColor.textPrimary)

                    Spacer(minLength: 6)

                    Text(
                        String(localized: "\(result.durationSeconds.formatted(.number.precision(.fractionLength(1)))) с")
                    )
                    .font(LAMFont.micro(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .monospacedDigit()
                }

                HStack(spacing: 8) {
                    Text(result.category.title.uppercased())
                    if result.timeToFirstToken > 0 {
                        Text(
                            String(localized: "TTFT \(result.timeToFirstToken.formatted(.number.precision(.fractionLength(1)))) с")
                        )
                    }
                    if result.tokensPerSecond > 0 {
                        Text(
                            String(localized: "\(result.tokensPerSecond.formatted(.number.precision(.fractionLength(1)))) ток/с")
                        )
                    }
                }
                .font(LAMFont.micro(9))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

                if !result.answer.isEmpty {
                    Text(result.answer)
                        .font(LAMFont.body(11.5))
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(LAMColor.surfaceMuted)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(LAMColor.border, lineWidth: 0.75)
                        )
                        .padding(.top, 1)
                }

                if let error = result.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(LAMFont.mono(9))
                        .foregroundStyle(LAMColor.warning)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var statusBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(result.passed ? LAMColor.accent : LAMColor.danger)

            Image(systemName: result.passed ? "checkmark" : "xmark")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(
                    result.passed ? LAMColor.onSignal : Color.white
                )
        }
        .frame(width: 14, height: 14)
        .padding(.top, 1)
        .accessibilityLabel(
            result.passed
                ? String(localized: "Пройдено") : String(localized: "Ошибка")
        )
    }
}
