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

            noteStrip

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
        HStack(alignment: .top, spacing: 12) {
            LAMIconTile(systemName: "brain.head.profile", side: 42)

            VStack(alignment: .leading, spacing: 7) {
                Text(MemoryEmbeddingModel.displayName)
                    .font(.system(.headline))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { tags }
                    VStack(alignment: .leading, spacing: 4) { tags }
                }
            }

            Spacer(minLength: 8)

            if memory.isWorking || memory.embeddingState == .loading {
                LAMActivityDots()
                    .padding(.top, 5)
            }
        }
    }

    @ViewBuilder
    private var tags: some View {
        LAMTag(
            text: "≈ \(MetricsFormatter.bytes(Int(MemoryEmbeddingModel.approximateBytes)))"
        )
        LAMTag(
            text: String(
                localized: "\(MemorySettings.embeddingDimension) измерений"
            )
        )
    }

    /// Mirrors the download footer in `ModelFamilyTile`, so both screens read
    /// their progress the same way.
    private func downloadProgress(_ progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                LAMActivityDots()

                Text(String(localized: "Скачивается"))
                    .font(LAMFont.micro(9.5))
                    .tracking(0.6)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                Text(
                    progress,
                    format: .percent.precision(.fractionLength(0))
                )
                .font(LAMFont.data(11))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
            }

            LAMProgressBar(
                value: progress,
                label: String(localized: "Модель эмбеддингов")
            )
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LAMColor.surfaceMuted.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
        )
    }

    private var noteStrip: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: noteStyle.icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(noteStyle.tint)
                .frame(width: 13, alignment: .center)
                .padding(.top, 1)

            Text(note)
                .font(LAMFont.mono(10.5))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var noteStyle: (icon: String, tint: Color) {
        switch memory.embeddingState {
        case .unavailable:
            ("exclamationmark.triangle", LAMColor.warning)
        case .notDownloaded:
            ("arrow.down.circle", LAMColor.accent)
        case .downloaded:
            ("info.circle", LAMColor.textTertiary)
        case .loading:
            ("hourglass", LAMColor.accent)
        case .ready:
            ("checkmark.circle", LAMColor.accent)
        case .failed:
            ("exclamationmark.triangle", LAMColor.danger)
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
                MemoryActionRow(
                    title: String(localized: "Скачать модель"),
                    icon: "arrow.down.circle",
                    role: .accent
                ) {
                    Task { await memory.downloadEmbeddingModel() }
                }
            }

        case .downloaded, .loading, .ready:
            VStack(spacing: 0) {
                MemoryActionRow(
                    title: String(localized: "Переиндексировать память"),
                    icon: "arrow.triangle.2.circlepath",
                    isEnabled: !memory.isWorking
                ) {
                    Task { await memory.rebuildEmbeddingIndex() }
                }

                actionDivider

                MemoryActionRow(
                    title: String(localized: "Пересоздать индекс"),
                    icon: "arrow.clockwise",
                    isEnabled: !memory.isWorking
                ) {
                    showsRecreate = true
                }

                actionDivider

                MemoryActionRow(
                    title: String(localized: "Выгрузить из памяти"),
                    icon: "eject",
                    isEnabled: !memory.isWorking
                ) {
                    Task { await memory.unloadEmbeddingModel() }
                }

                actionDivider

                deleteRow
            }

        case .failed:
            // `downloadEmbeddingModel` loads the checkpoint when it is already
            // on disk and downloads it otherwise, so one action covers both
            // kinds of failure.
            VStack(spacing: 0) {
                MemoryActionRow(
                    title: String(localized: "Повторить загрузку"),
                    icon: "arrow.clockwise",
                    role: .accent,
                    isEnabled: !memory.isWorking
                ) {
                    Task { await memory.downloadEmbeddingModel() }
                }

                actionDivider

                deleteRow
            }
        }
    }

    private var deleteRow: some View {
        MemoryActionRow(
            title: String(localized: "Удалить скачанную модель"),
            icon: "trash",
            role: .destructive,
            isEnabled: !memory.isWorking
        ) {
            showsDelete = true
        }
    }

    private var actionDivider: some View {
        LAMDivider()
            .padding(.leading, 46)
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
            String(localized: "Загрузится при явной переиндексации. Во время чата модель эмбеддингов не занимает память.")
        case .loading:
            String(localized: "Модель загружается. Чат не блокируется: текст уже сохраняется.")
        case .ready:
            String(localized: "Модель загружена. После 75 секунд простоя выгружается, чтобы освободить RAM.")
        case .failed(let reason):
            reason
        }
    }
}

/// One service action inside the embedding card: icon plate, label and a hover
/// fill on desktop. Kept flat until hovered so the card stays quiet.
private struct MemoryActionRow: View {
    enum Role {
        case standard
        case accent
        case destructive
    }

    let title: String
    let icon: String
    var role: Role = .standard
    var isEnabled = true
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(tileFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(tileBorder, lineWidth: 0.75)
                    )

                Text(title)
                    .font(LAMFont.label(13))
                    .foregroundStyle(labelColor)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 8)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isHovered && isEnabled
                            ? LAMColor.surfaceMuted.opacity(0.7)
                            : Color.clear
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private var tint: Color {
        switch role {
        case .standard: LAMColor.textSecondary
        case .accent: LAMColor.accent
        case .destructive: LAMColor.danger
        }
    }

    private var labelColor: Color {
        switch role {
        case .standard, .accent: LAMColor.textPrimary
        case .destructive: LAMColor.danger
        }
    }

    private var tileFill: Color {
        switch role {
        case .standard: LAMColor.surfaceMuted
        case .accent: LAMColor.accent.opacity(0.10)
        case .destructive: LAMColor.danger.opacity(0.08)
        }
    }

    private var tileBorder: Color {
        switch role {
        case .standard: LAMColor.border
        case .accent: LAMColor.accent.opacity(0.28)
        case .destructive: LAMColor.danger.opacity(0.22)
        }
    }
}
