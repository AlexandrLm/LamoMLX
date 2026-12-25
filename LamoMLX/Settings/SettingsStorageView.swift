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
            VStack(spacing: 0) {
                SettingsGroup {
                    summary
                    meteredRow
                }

                if library.activeDownload != nil || !library.queue.isEmpty {
                    downloadsSection
                }

                chatModelsSection
                if !storedDrafts.isEmpty { draftsSection }
                if !library.partialTargets.isEmpty { partialSection }
                VoiceModelsSection(title: String(localized: "Голос"), library: library)
                CompanionModelsSection(library: library)

                SettingsFootnote(
                    text: String(
                        localized:
                            "Файлы моделей внутри приложения. При удалении моделей чаты и блокноты сохраняются."
                    ))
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

    private var summary: some View {
        let used = library.totalDiskBytes
        let free = library.availableDiskBytes
        let isLow = (free ?? .max) < 2 * 1024 * 1024 * 1024

        return SettingsRow {
            VStack(alignment: .leading, spacing: 12) {
                LAMAdaptiveStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(localized: "Модели занимают"))
                        .font(LAMFont.heading)
                    Spacer(minLength: 8)
                    Text(ByteSizeFormatter.file(used))
                        .font(LAMFont.figure)
                        .monospacedDigit()
                }
                .foregroundStyle(LAMColor.textPrimary)

                if let free, used + free > 0 {
                    LAMDotMeter(
                        value: used > 0 ? max(Double(used) / Double(used + free), 0.02) : 0,
                        label: String(localized: "Доля места под модели"))
                }

                LAMAdaptiveStack(spacing: 8) {
                    Text(
                        String(
                            localized:
                                "Чат: \(library.downloadedVariants.count) · доп.: \(downloadedCompanionCount) · голос: \(downloadedVoiceCount)"
                        ))
                    Spacer(minLength: 8)
                    if let free {
                        Text(String(localized: "Свободно \(ByteSizeFormatter.file(free))"))
                            .foregroundStyle(isLow ? LAMColor.warning : LAMColor.textTertiary)
                    }
                }
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textTertiary)
            }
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

    private var meteredRow: some View {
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
    }

    @ViewBuilder
    private var downloadsSection: some View {
        SettingsSectionLabel(
            title: String(localized: "Загрузки"),
            help: SettingsHelp(
                title: String(localized: "Загрузки"),
                text: String(
                    localized:
                        "Модели скачиваются по очереди. Закрыть экран можно — загрузка продолжится."))
        )

        SettingsGroup {
            if let active = library.activeDownload {
                downloadRow(active, isActive: true)
            }
            ForEach(library.queue, id: \.self) { target in
                downloadRow(target, isActive: false)
            }
        }
    }

    private func downloadRow(_ target: ModelLibrary.DownloadTarget, isActive: Bool) -> some View {
        SettingsRow {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    LAMStateCapsule(
                        progress: isActive ? progressValue(for: target) ?? 0 : nil,
                        label: String(localized: "Скачивается \(target.title)"))
                    LAMCircleButton(
                        systemName: "xmark",
                        label: String(localized: "Отменить скачивание \(target.title)")
                    ) { library.cancel(target) }
                }
                Text(target.title)
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textSecondary)
                if isActive { WiFiWaitingLine(target: target, library: library) }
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

    @ViewBuilder
    private var chatModelsSection: some View {
        let variants = library.downloadedVariants.sorted {
            library.diskBytes(for: $0) > library.diskBytes(for: $1)
        }

        SettingsSectionLabel(
            title: String(localized: "Модели чата")
        ) {
            if !variants.isEmpty {
                Text(ByteSizeFormatter.file(variants.reduce(0) { $0 + library.diskBytes(for: $1) }))
            }
        }

        ModelCardGrid { ForEach(variants) { chatModelCard($0) } }

        if variants.isEmpty {
            SettingsGroup {
                NavigationLink {
                    SettingsModelsView(model: model, library: library)
                } label: {
                    SettingsIndexRow(title: String(localized: "Ни одна модель не скачана")) {
                        SettingsIndexCaption(text: String(localized: "Выбрать модель в каталоге"))
                    }
                }
                .buttonStyle(.lamRow)
            }
        }
    }

    private func chatModelCard(_ variant: ModelVariant) -> some View {
        let isActive = variant.id == model.variant.id

        return StoredModelCard(
            title: variant.title,
            size: ByteSizeFormatter.file(library.diskBytes(for: variant)),
            detail: lastUsedLabel(variant),
            state: isActive ? String(localized: "Активна") : nil,
            isStale: !isActive && ModelUsageLog.isStale(variant.id),
            canDelete: canDelete,
            onDelete: { pendingDeletion = variant }
        ) {
            if let family = ModelCatalog.family(for: variant) {
                HFAvatarBadge(author: family.author, side: 32)
            }
        }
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
        let size = ByteSizeFormatter.file(library.diskBytes(for: variant))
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

    private var draftsSection: some View {
        VStack(spacing: 0) {
            SettingsSectionLabel(title: String(localized: "Ускорители")) {
                Text(
                    ByteSizeFormatter.file(
                        storedDrafts.reduce(0) { $0 + library.diskBytes(for: $1) }))
            }

            ModelCardGrid { ForEach(storedDrafts) { draftCard($0) } }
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

    private func draftCard(_ draft: DraftModel) -> some View {
        let family = ModelCatalog.families.first { $0.id == draft.familyID }

        return StoredModelCard(
            title: draft.title,
            size: ByteSizeFormatter.file(library.diskBytes(for: draft)),
            detail: family?.title ?? "",
            state: model.selectedDraft(familyID: draft.familyID) == draft
                ? String(localized: "Включён") : nil,
            canDelete: canDelete,
            onDelete: { pendingDraftDeletion = draft }
        ) {
            LAMIconTile(systemName: "bolt")
        }
    }

    // MARK: - Partial

    @ViewBuilder
    private var partialSection: some View {
        SettingsSectionLabel(
            title: String(localized: "Незавершённые загрузки"),
            help: SettingsHelp(
                title: String(localized: "Незавершённые загрузки"),
                text: String(localized: "Можно докачать из библиотеки или удалить."))
        )

        SettingsGroup {
            ForEach(library.partialTargets, id: \.self) { target in
                SettingsRow {
                    HStack(spacing: 8) {
                        SettingsRowLabel(title: target.title)
                        Spacer(minLength: 8)
                        if let bytes = library.diskUsage[target.repositoryID] {
                            SettingsValue(text: ByteSizeFormatter.file(bytes))
                        }
                    }
                }
            }
        }

        Button(String(localized: "Очистить")) { confirmsPartialCleanup = true }
            .buttonStyle(LAMSecondaryButtonStyle())
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.top, 12)
    }
}

/// A model on disk, laid out like `ModelCard`: what it is, how much it takes
/// and the way to delete it.
private struct StoredModelCard<Icon: View>: View {
    let title: String
    let size: String
    let detail: String
    /// "Active", "On": the model that is in use now.
    var state: String?
    var isStale = false
    let canDelete: Bool
    let onDelete: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 10) {
            icon

            VStack(alignment: .leading, spacing: 2) {
                LAMAdaptiveStack(spacing: 6) {
                    Text(title)
                        .font(LAMFont.rowTitle)
                        .foregroundStyle(LAMColor.textPrimary)
                        .minimumScaleFactor(0.85)
                    LAMBadge(text: size)
                }
                LAMAdaptiveStack(spacing: 6) {
                    if let state { LAMStatusCaption(text: state, dot: LAMColor.accent) }
                    Text(detail)
                        .font(LAMFont.note)
                        .foregroundStyle(isStale ? LAMColor.warning : LAMColor.textSecondary)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            LAMCircleButton(
                systemName: "trash", label: String(localized: "Удалить \(title)"), action: onDelete
            )
            .disabled(!canDelete)
        }
        .lamCard()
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
