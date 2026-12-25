import SwiftUI

struct ModelDownloadView: View {
    let progress: Double
    let approximateSize: String
    var onCancel: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            LAMWordmark(dotSize: 3.2, spacing: 2.7, isLive: true)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(Int(progress * 100))")
                    .font(.system(size: 54, weight: .medium, design: .monospaced))
                    .foregroundStyle(LAMColor.textPrimary)

                Text("%")
                    .font(LAMFont.figure)
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(.top, 38)

            LAMProgressBar(value: progress)
                .frame(maxWidth: 260)
                .padding(.top, 24)

            VStack(spacing: 6) {
                Text(String(localized: "Скачивание модели"))
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)

                Text(String(localized: "Один раз · \(approximateSize)"))
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(.top, 24)

            if let onCancel {
                Button(String(localized: "Отменить"), action: onCancel)
                    .buttonStyle(LAMSecondaryButtonStyle())
                    .padding(.top, 24)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LAMColor.background)
    }
}

/// Quiet stand-in shown under the first prompt while the checkpoint is
/// prepared. It looks like the regular "thinking" row, so loading weights is
/// invisible to the user.
struct ModelPreparingRow: View {
    var body: some View {
        AnswerStatusLine(text: String(localized: "Загружаю модель…"))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ModelErrorView: View {
    let message: String
    let canResume: Bool
    let onRetry: () -> Void

    var body: some View {
        EmptyStateCard(
            icon: "exclamationmark.triangle",
            title: String(localized: "Не удалось загрузить модель"),
            message: message
        ) {
            Button(canResume ? String(localized: "Продолжить") : String(localized: "Повторить")) {
                onRetry()
            }
            .buttonStyle(LAMPrimaryButtonStyle())
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LAMColor.background)
    }
}
