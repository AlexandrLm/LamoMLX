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
                    .font(LAMFont.mono(16))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(.top, 38)

            LAMProgressBar(value: progress)
                .frame(maxWidth: 260)
                .padding(.top, 24)

            VStack(spacing: 6) {
                Text(String(localized: "Скачивание модели"))
                    .font(LAMFont.label(14))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(String(localized: "Один раз · \(approximateSize)"))
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(.top, 22)

            if let onCancel {
                Button(String(localized: "Отмена"), action: onCancel)
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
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
        HStack(spacing: 9) {
            LAMActivityDots(active: true)

            Text(String(localized: "Загружаю модель…"))
                .font(LAMFont.mono(11))
                .foregroundStyle(LAMColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
    }
}

struct ModelErrorView: View {
    let message: String
    let canResume: Bool
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            LAMIconTile(systemName: "exclamationmark", side: 46)

            VStack(spacing: 9) {
                Text(String(localized: "Не удалось загрузить модель"))
                    .font(LAMFont.display(21))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(message)
                    .font(LAMFont.body(14))
                    .foregroundStyle(LAMColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .frame(maxWidth: 420)
            }

            Button(canResume ? String(localized: "Продолжить") : String(localized: "Повторить")) {
                onRetry()
            }
            .buttonStyle(LAMPrimaryButtonStyle())
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LAMColor.background)
    }
}
