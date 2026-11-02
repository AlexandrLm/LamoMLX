import SwiftUI

/// First screen before a checkpoint is loaded.
struct WelcomeView: View {
    let model: ChatModel
    let library: ModelLibrary
    let onLoad: () -> Void

    var body: some View {
        VStack(spacing: 26) {
            Image(systemName: "sparkles")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 92, height: 92)
                .glassEffect(
                    .regular.tint(Color.accentColor.opacity(0.16)),
                    in: Circle()
                )

            VStack(spacing: 7) {
                Text("Приватный чат")
                    .font(.title2.weight(.semibold))
                Text(model.variant.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text(
                library.isDownloaded(model.variant)
                    ? "Модель уже скачана — загрузка в память займёт несколько секунд."
                    : "Ответы генерируются на устройстве. Модель скачается один раз — \(model.variant.approximateSize) с Hugging Face."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 380)

            Button {
                onLoad()
            } label: {
                Text("Загрузить модель")
                    .font(.body.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(!canLoadModel)

            if !canLoadModel {
                Text("Дождитесь окончания скачивания в настройках.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            #if targetEnvironment(simulator)
                Label(
                    "Симулятор iOS не поддерживает MLX. Запустите на iPhone, iPad или Mac.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            #endif
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var canLoadModel: Bool {
        library.activeDownloadID == nil || library.isDownloaded(model.variant)
    }
}
