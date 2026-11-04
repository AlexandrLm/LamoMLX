import SwiftUI

@MainActor
struct MemoryModelCard: View {
    let model: ChatModel
    @State private var showsDelete = false

    private var memory: MemoryController { model.memory }

    var body: some View {
        SettingsCard(
            title: "Модель эмбеддингов",
            icon: "square.stack.3d.up",
            subtitle: stateLabel
        ) {
            HStack(spacing: 12) {
                LAMIconTile(systemName: "brain.head.profile", side: 38)

                VStack(alignment: .leading, spacing: 4) {
                    Text(MemoryEmbeddingModel.displayName)
                        .font(LAMFont.label(14))
                        .foregroundStyle(LAMColor.textPrimary)
                    Text(
                        "≈ \(MetricsFormatter.bytes(Int(MemoryEmbeddingModel.approximateBytes)))"
                            + " · 768 измерений · 8-bit")
                        .font(LAMFont.mono(10))
                        .foregroundStyle(LAMColor.textTertiary)
                }

                Spacer(minLength: 8)

                if memory.embeddingState == .loading {
                    LAMActivityDots()
                }
            }

            if let progress = memory.embeddingDownloadProgress {
                LAMDotMeter(value: progress)
                Text("\(MetricsFormatter.percent(progress))%")
                    .font(LAMFont.micro(9))
                    .foregroundStyle(LAMColor.textTertiary)
            }

            Text(note)
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            LAMDivider()

            if memory.embeddingState == .notDownloaded {
                actionButton("Скачать модель", icon: "arrow.down.circle") {
                    await memory.downloadEmbeddingModel()
                }
            } else {
                actionButton("Переиндексировать память", icon: "arrow.triangle.2.circlepath") {
                    await memory.rebuildEmbeddingIndex()
                }
                .disabled(memory.embeddingState != .ready && memory.embeddingState != .downloaded)

                actionButton("Выгрузить из памяти", icon: "eject") {
                    await memory.unloadEmbeddingModel()
                }

                Button(role: .destructive) {
                    showsDelete = true
                } label: {
                    Label("Удалить скачанную модель", systemImage: "trash")
                        .font(LAMFont.micro(10))
                        .foregroundStyle(LAMColor.danger)
                }
                .buttonStyle(.plain)
            }
        }
        .confirmationDialog(
            "Удалить модель эмбеддингов?",
            isPresented: $showsDelete,
            titleVisibility: .visible
        ) {
            Button("Удалить модель", role: .destructive) {
                Task { await memory.deleteEmbeddingModel() }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Воспоминания останутся и продолжат искаться через FTS5. Семантический поиск отключится до повторного скачивания.")
        }
    }

    private var stateLabel: String {
        switch memory.embeddingState {
        case .unavailable: "недоступна"
        case .notDownloaded: "не скачана"
        case .downloaded: "скачана"
        case .loading: "загрузка"
        case .ready: "готова"
        case .failed: "ошибка"
        }
    }

    private var note: String {
        switch memory.embeddingState {
        case .unavailable:
            "База памяти не открылась. Семантический поиск недоступен."
        case .notDownloaded:
            "Без модели остаются FTS5 и NaturalLanguage. Скачайте её один раз — дальше всё работает офлайн."
        case .downloaded:
            "Загрузится в память при первом семантическом поиске и выгрузится после простоя."
        case .loading:
            "Модель загружается. Чат не блокируется: до готовности работает резервный поиск."
        case .ready:
            "Модель загружена. После 75 секунд простоя выгружается, чтобы освободить RAM."
        case .failed(let reason):
            reason
        }
    }

    private func actionButton(
        _ title: String, icon: String, action: @escaping () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: icon)
                .font(LAMFont.label(13))
                .foregroundStyle(LAMColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .disabled(memory.isWorking)
    }
}
