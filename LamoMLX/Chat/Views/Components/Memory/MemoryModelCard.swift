import SwiftUI

@MainActor
struct MemoryModelCard: View {
    let model: ChatModel
    @State private var showsDelete = false
    @State private var showsRecreate = false

    private var memory: MemoryController { model.memory }

    var body: some View {
        SettingsCard(
            title: String(localized: "Модель эмбеддингов"),
            icon: "square.stack.3d.up",
            subtitle: stateLabel
        ) {
            header

            if let progress = memory.embeddingDownloadProgress {
                downloadProgress(progress)
            }

            Text(note)
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if memory.isAvailable {
                LAMDivider()
                actions
            }
        }
        .confirmationDialog(
            String(localized: "Удалить модель эмбеддингов?"),
            isPresented: $showsDelete,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Удалить модель"), role: .destructive) {
                Task { await memory.deleteEmbeddingModel() }
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: {
            Text(String(localized: "Воспоминания и фрагменты останутся и продолжат искаться через FTS5. Эмбеддинги не будут создаваться до повторного скачивания."))
        }
        .confirmationDialog(
            String(localized: "Пересоздать индекс памяти?"),
            isPresented: $showsRecreate,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Пересоздать"), role: .destructive) {
                Task { await memory.recreateEmbeddingIndex() }
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: {
            Text(String(localized: "Векторы будут удалены и созданы заново на этом устройстве. Воспоминания, история чатов и поиск по ключевым словам останутся."))
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            LAMIconTile(systemName: "brain.head.profile", side: 38)

            VStack(alignment: .leading, spacing: 6) {
                Text(MemoryEmbeddingModel.displayName)
                    .font(LAMFont.label(14))
                    .foregroundStyle(LAMColor.textPrimary)

                // The active space follows the dimension chosen in settings,
                // so the caption must not pin it to the checkpoint's 768.
                HStack(spacing: 6) {
                    LAMTag(
                        text: "≈ \(MetricsFormatter.bytes(Int(MemoryEmbeddingModel.approximateBytes)))"
                    )
                    LAMTag(
                        text: String(
                            localized: "\(MemorySettings.embeddingDimension) измерений")
                    )
                }
            }

            Spacer(minLength: 8)

            if memory.embeddingState == .loading {
                LAMActivityDots()
            }
        }
    }

    /// Mirrors the download footer in `ModelFamilyTile`, so both screens read
    /// their progress the same way.
    private func downloadProgress(_ progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(String(localized: "Скачивается"))
                    .font(LAMFont.micro(9.5))
                    .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                Text(
                    progress,
                    format: .percent.precision(.fractionLength(0))
                )
                .font(LAMFont.data(10))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
            }

            LAMProgressBar(value: progress, label: String(localized: "Модель эмбеддингов"))
        }
    }

    // MARK: - Actions

    @ViewBuilder
    private var actions: some View {
        switch memory.embeddingState {
        case .unavailable:
            EmptyView()

        case .notDownloaded:
            // While the download runs the progress block carries the state;
            // a second tappable button would only be disabled noise.
            if !memory.isWorking {
                actionButton(String(localized: "Скачать модель"), icon: "arrow.down.circle") {
                    await memory.downloadEmbeddingModel()
                }
            }

        case .downloaded, .loading, .ready:
            actionButton(String(localized: "Переиндексировать память"), icon: "arrow.triangle.2.circlepath") {
                await memory.rebuildEmbeddingIndex()
            }
            actionButton(String(localized: "Пересоздать индекс"), icon: "arrow.clockwise") {
                showsRecreate = true
            }
            actionButton(String(localized: "Выгрузить из памяти"), icon: "eject") {
                await memory.unloadEmbeddingModel()
            }
            deleteButton

        case .failed:
            // `downloadEmbeddingModel` loads the checkpoint when it is already
            // on disk and downloads it otherwise, so one action covers both
            // kinds of failure.
            actionButton(String(localized: "Повторить загрузку"), icon: "arrow.clockwise") {
                await memory.downloadEmbeddingModel()
            }
            deleteButton
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            showsDelete = true
        } label: {
            Label(String(localized: "Удалить скачанную модель"), systemImage: "trash")
                .font(LAMFont.micro(10))
                .foregroundStyle(LAMColor.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(memory.isWorking)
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
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(memory.isWorking)
    }

    // MARK: - Copy

    private var stateLabel: String {
        if let percent = downloadPercent {
            return String(localized: "Скачивание \(percent)")
        }

        switch memory.embeddingState {
        case .unavailable: return String(localized: "недоступна")
        case .notDownloaded: return String(localized: "не скачана")
        case .downloaded: return String(localized: "скачана")
        case .loading: return String(localized: "загрузка")
        case .ready: return String(localized: "готова")
        case .failed: return String(localized: "ошибка")
        }
    }

    private var downloadPercent: String? {
        guard let progress = memory.embeddingDownloadProgress else { return nil }
        return progress.formatted(.percent.precision(.fractionLength(0)))
    }

    private var note: String {
        switch memory.embeddingState {
        case .unavailable:
            String(localized: "База памяти не открылась. Семантический поиск недоступен.")
        case .notDownloaded:
            String(localized: "Без модели останется только FTS5. Скачайте её один раз — эмбеддинги будут создаваться офлайн.")
        case .downloaded:
            String(localized: "Загрузится, когда понадобится создать эмбеддинги, и выгрузится после простоя.")
        case .loading:
            String(localized: "Модель загружается. Чат не блокируется: текст уже сохраняется.")
        case .ready:
            String(localized: "Модель загружена. После 75 секунд простоя выгружается, чтобы освободить RAM.")
        case .failed(let reason):
            reason
        }
    }
}
