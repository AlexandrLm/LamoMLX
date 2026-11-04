import SwiftUI

struct ModelDownloadView: View {
    let progress: Double
    let approximateSize: String

    var body: some View {
        VStack(spacing: 22) {
            Text("\(Int(progress * 100))%")
                .font(.system(size: 52, weight: .semibold, design: .rounded))
                .monospacedDigit()

            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(.accentColor)
                .frame(maxWidth: 240)

            VStack(spacing: 4) {
                Text("Скачивание модели")
                    .font(.headline)
                Text("Один раз · \(approximateSize)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Quiet stand-in shown under the first prompt while the checkpoint is
/// prepared. It looks like the regular "thinking" row, so loading weights is
/// invisible to the user.
struct ModelPreparingRow: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.mini)
            Text("Загружаю модель…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 1)
    }
}

struct ModelErrorView: View {
    let message: String
    let canResume: Bool
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 34))
                .foregroundStyle(.orange)

            VStack(spacing: 7) {
                Text("Не удалось загрузить модель")
                    .font(.headline)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .frame(maxWidth: 420)
            }

            Button(canResume ? "Продолжить" : "Повторить") {
                onRetry()
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
