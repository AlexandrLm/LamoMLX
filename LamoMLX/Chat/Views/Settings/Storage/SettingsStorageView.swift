import SwiftUI

/// Everything the app's models take on disk, in one place: what is
/// downloading, chat checkpoints with their real size and last use, the
/// voice-call models, helper models and leftovers of interrupted downloads.
struct SettingsStorageView: View {
    let model: ChatModel
    let library: ModelLibrary

    @State private var pendingDeletion: ModelVariant?
    @State private var pendingDraftDeletion: DraftModel?
    @State private var confirmsPartialCleanup = false

    var body: some View {
        SettingsScreen(title: String(localized: "Хранилище")) {
            VStack(alignment: .leading, spacing: 14) {
                summaryCard

                if library.activeDownload != nil || !library.queue.isEmpty {
                    downloadsCard
                }

                chatModelsCard
                if !storedDrafts.isEmpty {
                    draftsCard
                }
                voiceModelsSection
                companionsCard
                networkCard

                if !library.partialTargets.isEmpty {
                    partialCard
                }

                Text(
                    String(
                        localized:
                            "Файлы моделей внутри приложения. При удалении моделей чаты и блокноты сохраняются."
                    )
                )
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            }
        }
        .task { library.refresh() }
        .confirmationDialog(
            String(localized: "Удалить модель?"),
            isPresented: deletionBinding,
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { variant in
            Button(String(localized: "Удалить"), role: .destructive) {
                pendingDeletion = nil
                Task { await model.removeVariant(variant, library: library) }
            }
            Button(String(localized: "Отмена"), role: .cancel) { pendingDeletion = nil }
        } message: { variant in
            Text(deletionMessage(for: variant))
        }
        .confirmationDialog(
            String(localized: "Очистить незавершённые загрузки?"),
            isPresented: $confirmsPartialCleanup,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Очистить"), role: .destructive) {
                do {
                    try library.deletePartialDownloads()
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: {
            Text(
                String(
                    localized:
                        "Уже скачанные части будут удалены; при следующем скачивании модель загрузится заново."
                ))
        }
    }

    // MARK: - Summary

    private var summaryCard: some View {
        let used = library.totalDiskBytes
        let free = library.availableDiskBytes
        let fraction: Double? = free.map { free in
            let total = Double(used + free)
            return total > 0 ? Double(used) / total : 0
        }

        return CardSurface {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Модели занимают"))
                            .font(.system(.caption))
                            .foregroundStyle(LAMColor.textSecondary)
                        Text(ByteSizeFormatter.label(used))
                            .font(.system(.title2, weight: .semibold))
                            .foregroundStyle(LAMColor.textPrimary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    if let free {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(localized: "Свободно"))
                                .font(.system(.caption))
                                .foregroundStyle(LAMColor.textSecondary)
                            Text(ByteSizeFormatter.label(free))
                                .font(.system(.headline))
                                .foregroundStyle(
                                    free < 2 * 1024 * 1024 * 1024
                                        ? LAMColor.warning : LAMColor.textPrimary
                                )
                                .monospacedDigit()
                        }
                    }
                }

                if let fraction {
                    LAMProgressBar(value: fraction)
                        .accessibilityLabel(String(localized: "Доля места под модели"))
                }

                Text(
                    String(
                        localized:
                            "Чат: \(library.downloadedVariants.count) · доп.: \(downloadedCompanionCount) · голос: \(downloadedVoiceCount)"
                    )
                )
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(16)
        }
        .accessibilityElement(children: .combine)
    }

    private var downloadedCompanionCount: Int {
        CompanionModel.allCases.count { library.isDownloaded($0) }
            + DraftModel.all.count { library.isDownloaded($0) }
    }

    private var downloadedVoiceCount: Int {
        VoiceModel.allCases.count { library.isDownloaded($0) }
    }

    // MARK: - Downloads

    private var networkCard: some View {
        CardSurface {
            SettingsToggleRow(
                title: String(localized: "Скачивать без Wi‑Fi"),
                isOn: Binding(
                    get: { DownloadConsent.shared.allowsMetered },
                    set: { DownloadConsent.shared.allowsMetered = $0 }),
                help: SettingsHelp(
                    title: String(localized: "Скачивать без Wi‑Fi"),
                    text: String(
                        localized:
                            "Модели занимают от сотен мегабайт до нескольких гигабайт. Если выключено, перед скачиванием по мобильной сети или через режим модема приложение спросит, начать сразу или дождаться Wi‑Fi."
                    ))
            )
            .padding(16)
        }
    }

    private var downloadsCard: some View {
        SettingsCard(
            title: String(localized: "Загрузки"),
            icon: "arrow.down.circle"
        ) {
            VStack(spacing: 10) {
                if let active = library.activeDownload {
                    downloadRow(active, isActive: true)
                }
                ForEach(library.queue, id: \.self) { target in
                    downloadRow(target, isActive: false)
                }
                Text(String(localized: "Модели скачиваются по очереди. Закрыть экран можно — загрузка продолжится."))
                    .font(.system(.caption2))
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func downloadRow(_ target: ModelLibrary.DownloadTarget, isActive: Bool) -> some View {
        let progress = progressValue(for: target)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(target.title)
                    .font(.system(.subheadline, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if isActive, let progress {
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .font(.system(.caption, weight: .medium))
                        .foregroundStyle(LAMColor.textSecondary)
                        .monospacedDigit()
                } else if !isActive {
                    Text(String(localized: "В очереди"))
                        .font(.system(.caption))
                        .foregroundStyle(LAMColor.textTertiary)
                }
                Button(String(localized: "Отменить")) { library.cancel(target) }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            }
            if isActive {
                LAMProgressBar(value: progress ?? 0)
                WiFiWaitingLine(target: target, library: library)
            }
        }
    }

    private func progressValue(for target: ModelLibrary.DownloadTarget) -> Double? {
        let state: ModelLibrary.ModelState
        switch target {
        case .variant(let id):
            guard let variant = ModelCatalog.variants.first(where: { $0.id == id }) else { return nil }
            state = library.status(for: variant)
        case .companion(let companion):
            state = library.status(for: companion)
        case .draft(let draft):
            state = library.status(for: draft)
        }
        if case .downloading(let value) = state { return value }
        return nil
    }

    // MARK: - Chat models

    private var chatModelsCard: some View {
        let variants = library.downloadedVariants.sorted {
            library.diskBytes(for: $0) > library.diskBytes(for: $1)
        }
        return SettingsCard(
            title: String(localized: "Модели чата"),
            icon: "cpu",
            subtitle: variants.isEmpty ? nil : ByteSizeFormatter.label(
                variants.reduce(0) { $0 + library.diskBytes(for: $1) })
        ) {
            if variants.isEmpty {
                NavigationLink {
                    SettingsModelsView(model: model, library: library)
                } label: {
                    HStack(spacing: 10) {
                        LAMIconTile(systemName: "square.grid.2x2", side: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "Ни одна модель не скачана"))
                                .font(.system(.subheadline, weight: .medium))
                                .foregroundStyle(LAMColor.textPrimary)
                            Text(String(localized: "Выбрать модель в каталоге"))
                                .font(.system(.caption))
                                .foregroundStyle(LAMColor.textSecondary)
                        }
                        Spacer(minLength: 8)
                        Text(String(localized: "Открыть"))
                            .font(.system(.footnote, weight: .medium))
                            .foregroundStyle(LAMColor.link)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(variants.enumerated()), id: \.element.id) { index, variant in
                        if index > 0 { LAMDivider() }
                        chatModelRow(variant)
                    }
                }
            }
        }
    }

    private func chatModelRow(_ variant: ModelVariant) -> some View {
        let isActive = variant.id == model.variant.id
        let stale = !isActive && ModelUsageLog.isStale(variant.id)

        return HStack(spacing: 12) {
            if let family = ModelCatalog.family(for: variant) {
                HFAvatarBadge(author: family.author, side: 30)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(variant.title)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                    if isActive {
                        LAMBadge(
                            text: String(localized: "Активна"),
                            tint: LAMColor.accent,
                            fill: .tinted(LAMColor.accent),
                            borderTint: .clear,
                            size: .compact,
                            tracking: 0.3
                        )
                    }
                }
                Text(verbatim: "\(ByteSizeFormatter.label(library.diskBytes(for: variant))) · \(lastUsedLabel(variant))")
                    .font(.system(.caption))
                    .foregroundStyle(stale ? LAMColor.warning : LAMColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(role: .destructive) {
                pendingDeletion = variant
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(canDelete ? LAMColor.danger : LAMColor.textTertiary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canDelete)
            .accessibilityLabel(String(localized: "Удалить \(variant.title)"))
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var canDelete: Bool {
        !model.isBusy && !model.isGenerating
    }

    private func lastUsedLabel(_ variant: ModelVariant) -> String {
        guard let date = ModelUsageLog.lastUsed(variant.id) else {
            return String(localized: "ещё не запускалась")
        }
        let days = Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0
        if days <= 0 { return String(localized: "использовалась сегодня") }
        if ModelUsageLog.isStale(variant.id) {
            return String(localized: "не использовалась \(days) дн.")
        }
        return String(localized: "использовалась \(days) дн. назад")
    }

    private func deletionMessage(for variant: ModelVariant) -> String {
        let size = ByteSizeFormatter.label(library.diskBytes(for: variant))
        if variant.id == model.variant.id,
            let fallback = ChatModel.fallbackVariant(
                after: variant, downloaded: library.downloadedVariants)
        {
            return String(
                localized: "Освободится \(size). Чат переключится на \(fallback.title), диалоги сохранятся."
            )
        }
        if variant.id == model.variant.id {
            return String(
                localized: "Освободится \(size). Это единственная скачанная модель: следующее сообщение скачает её снова."
            )
        }
        return String(localized: "Освободится \(size). Модель можно скачать снова.")
    }

    private var deletionBinding: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )
    }

    // MARK: - Drafters

    /// Only what takes space: drafters are chosen and downloaded on the page
    /// of their model.
    private var storedDrafts: [DraftModel] {
        DraftModel.all.filter { library.isDownloaded($0) }
    }

    private var draftsCard: some View {
        SettingsCard(
            title: String(localized: "Ускорители"),
            icon: "bolt",
            subtitle: ByteSizeFormatter.label(
                storedDrafts.reduce(0) { $0 + library.diskBytes(for: $1) })
        ) {
            VStack(spacing: 0) {
                ForEach(Array(storedDrafts.enumerated()), id: \.element.id) { index, draft in
                    if index > 0 { LAMDivider() }
                    draftRow(draft)
                }
            }
        }
        .confirmationDialog(
            String(localized: "Удалить \(pendingDraftDeletion?.title ?? "")?"),
            isPresented: Binding(
                get: { pendingDraftDeletion != nil },
                set: { if !$0 { pendingDraftDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingDraftDeletion
        ) { draft in
            Button(String(localized: "Удалить"), role: .destructive) {
                pendingDraftDeletion = nil
                model.removeDraft(draft, library: library)
            }
            Button(String(localized: "Отмена"), role: .cancel) { pendingDraftDeletion = nil }
        } message: { _ in
            Text(DraftModelCard.deletionMessage)
        }
    }

    private func draftRow(_ draft: DraftModel) -> some View {
        let isActive = model.selectedDraft(familyID: draft.familyID) == draft
        let family = ModelCatalog.families.first { $0.id == draft.familyID }

        return HStack(spacing: 12) {
            LAMIconTile(systemName: "bolt", side: 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(draft.title)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                    if isActive {
                        LAMBadge(
                            text: String(localized: "Включён"),
                            tint: LAMColor.accent,
                            fill: .tinted(LAMColor.accent),
                            borderTint: .clear,
                            size: .compact,
                            tracking: 0.3
                        )
                    }
                }
                Text(
                    verbatim: [ByteSizeFormatter.label(library.diskBytes(for: draft)), family?.title]
                        .compactMap { $0 }.joined(separator: " · ")
                )
                .font(.system(.caption))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(role: .destructive) {
                pendingDraftDeletion = draft
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(canDelete ? LAMColor.danger : LAMColor.textTertiary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canDelete)
            .accessibilityLabel(String(localized: "Удалить \(draft.title)"))
        }
        .padding(.vertical, 8)
    }

    // MARK: - Voice models

    private var voiceModelsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardSectionHeader(title: String(localized: "Голос")) {
                SettingsInfoButton(
                    help: SettingsHelp(
                        title: String(localized: "Голос"),
                        text: String(localized: "Скачиваются при первом звонке и работают офлайн")
                    ),
                    side: 15
                )
            }
            .padding(.horizontal, 4)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 250), spacing: 8, alignment: .top)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(VoiceModel.allCases) { voice in
                    VoiceModelCard(voice: voice, library: library)
                }
            }
        }
    }

    // MARK: - Companions

    private var companionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardSectionHeader(title: String(localized: "Дополнительные модели")) {
                SettingsInfoButton(
                    help: SettingsHelp(
                        title: String(localized: "Дополнительные модели"),
                        text: String(
                            localized:
                                "Помогают блокнотам искать и распознавать документы. Без них всё работает на системном поиске и OCR Apple."
                        )
                    ),
                    side: 15
                )
            }
            .padding(.horizontal, 4)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 250), spacing: 8, alignment: .top)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(CompanionModel.allCases) { companion in
                    CompanionModelCard(companion: companion, library: library)
                }
            }
        }
    }

    // MARK: - Partial

    private var partialCard: some View {
        let bytes = library.partialTargets.reduce(0) { $0 + (library.diskUsage[$1.repositoryID] ?? 0) }
        return SettingsCard(
            title: String(localized: "Незавершённые загрузки"),
            icon: "exclamationmark.arrow.circlepath",
            subtitle: bytes > 0 ? ByteSizeFormatter.label(bytes) : nil
        ) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(library.partialTargets, id: \.self) { target in
                    HStack {
                        Text(target.title)
                            .font(.system(.footnote))
                            .foregroundStyle(LAMColor.textSecondary)
                        Spacer(minLength: 8)
                        if let bytes = library.diskUsage[target.repositoryID] {
                            Text(ByteSizeFormatter.label(bytes))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(LAMColor.textTertiary)
                        }
                    }
                }
                HStack {
                    Text(String(localized: "Можно докачать из библиотеки или удалить."))
                        .font(.system(.caption2))
                        .foregroundStyle(LAMColor.textTertiary)
                    Spacer(minLength: 8)
                    Button(String(localized: "Очистить")) { confirmsPartialCleanup = true }
                        .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                }
            }
        }
    }
}

#if DEBUG
    #Preview("Хранилище") {
        NavigationStack {
            SettingsStorageView(
                model: .preview(),
                library: .preview(
                    downloaded: Set(ModelCatalog.families.prefix(2).flatMap { $0.variants.prefix(2) }.map(\.id))
                )
            )
        }
    }
#endif
