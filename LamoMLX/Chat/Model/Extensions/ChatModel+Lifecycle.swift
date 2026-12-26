import Foundation
import os

extension ChatModel {
    /// Applies a new checkpoint. A live session owns one set of weights, so it
    /// is rebuilt with the new model. The transcript is preserved.
    func activateVariant(_ newVariant: ModelVariant) async {
        guard newVariant != variant, !isBusy else { return }

        switch phase {
        case .idle:
            applyVariant(newVariant)
        case .failed:
            applyVariant(newVariant)
            offersDownloadResume = false
            phase = .idle
        case .ready:
            guard !isGenerating else { return }
            isSwitchingVariant = true
            defer { isSwitchingVariant = false }

            await engine.unload()
            applyVariant(newVariant)
            phase = .idle
            await load()
        case .downloading, .loading:
            return
        }
    }

    /// Starts downloading and loading a checkpoint picked in the first-launch
    /// flow, so the chat opens on a ready model. The regular first-message path
    /// (`loadAndSendPending`) stays separate: it has a prompt to send first.
    func startModelFromOnboarding(_ newVariant: ModelVariant) {
        guard !isGenerating, !isBusy, pendingPrompt == nil else { return }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            let wasReady = self.isReady
            if newVariant != self.variant {
                await self.activateVariant(newVariant)
            }
            // From a ready session `activateVariant` has already swapped and
            // loaded the checkpoint; only the idle and failed paths still
            // need `load()`.
            guard !Task.isCancelled, !wasReady else { return }
            switch self.phase {
            case .idle, .failed:
                await self.load()
            default:
                break
            }
        }
    }

    /// Drops the in-memory checkpoint and returns to the welcome screen. The
    /// transcript stays in memory and on disk, so the next model can continue
    /// the same conversation.
    func releaseModel() async {
        guard isReady, !isGenerating, !isBusy else { return }
        await engine.unload()
        offersDownloadResume = false
        phase = .idle
    }

    /// Removes a checkpoint's files. The active model is unloaded first;
    /// when it was the active one and another checkpoint is on device, the
    /// chat switches to that one, so the next message does not start a
    /// download. Returns the variant switched to, if any.
    @discardableResult
    func removeVariant(_ target: ModelVariant, library: ModelLibrary) async -> ModelVariant? {
        guard !isGenerating, !isBusy else {
            library.errorMessage = String(localized: "Дождитесь окончания ответа — модель сейчас занята.")
            return nil
        }
        // A loaded checkpoint is memory-mapped from its files. Unload it first
        // so deleting the cache cannot pull files out from under it.
        if target.id == variant.id, isReady {
            await releaseModel()
            guard !isReady else {
                library.errorMessage =
                    String(localized: "Не удалось выгрузить модель из памяти — файлы не удалены.")
                return nil
            }
        }
        do {
            try library.delete(target)
        } catch {
            library.errorMessage = error.localizedDescription
            return nil
        }
        guard target.id == variant.id,
            let fallback = Self.fallbackVariant(
                after: target, downloaded: library.downloadedVariants)
        else { return nil }
        applyVariant(fallback)
        return fallback
    }

    /// The checkpoint to use after `removed` is deleted: the same family
    /// first, then a recommended one, then the smallest.
    static func fallbackVariant(
        after removed: ModelVariant, downloaded: [ModelVariant]
    ) -> ModelVariant? {
        let candidates = downloaded.filter { $0.id != removed.id }
        return candidates.first { $0.familyID == removed.familyID }
            ?? candidates.first { $0.isRecommended }
            ?? candidates.min { $0.weightsBytes < $1.weightsBytes }
    }

    func applyVariant(_ newVariant: ModelVariant) {
        // Switching from a failed first load should not leave a prompt queued
        // for the old checkpoint. Put it back into the composer instead.
        restorePendingPromptToDraft(supportsImages: newVariant.supportsImages)
        isPreparingModel = false
        if !newVariant.supportsImages {
            // A text checkpoint cannot see photos or PDF pages; keep the
            // text files that still work with it.
            pendingAttachments.removeAll { $0.kind != .text }
        }
        dismissAttachmentNotice()

        let previousFamily = variant.familyID
        variant = newVariant
        defaults.set(newVariant.id, forKey: Self.variantDefaultsKey)

        // Each family keeps its own parameters: the one being left is
        // remembered, the one being entered gets its saved values or the
        // model card's recommendation. The system prompt is shared.
        var base = settings
        if newVariant.familyID != previousFamily {
            FamilySettingsStore.save(settings, familyID: previousFamily, defaults: defaults)
            base = Self.familySettings(
                for: newVariant, keeping: settings, defaults: defaults)
        }

        // The context budget follows the checkpoint: MiniCPM5 stops at 131K,
        // and switching back from a larger preset must not keep an impossible
        // value in the settings draft.
        let adapted = newVariant.adaptedSettings(base)
        if adapted != settings {
            settings = adapted
            persistSettings()
        }
    }

    /// Saved parameters of the variant's family, or its recommendation when
    /// the family was never configured. Only the prompt comes from `current`.
    static func familySettings(
        for variant: ModelVariant, keeping current: GenerationSettings,
        defaults: UserDefaults = .standard
    ) -> GenerationSettings {
        if var stored = FamilySettingsStore.load(familyID: variant.familyID, defaults: defaults) {
            stored.systemPrompt = current.systemPrompt
            return stored
        }
        var fresh = variant.recommendedSettings()
        fresh.systemPrompt = current.systemPrompt
        return fresh
    }

    func restorePendingPromptToDraft(supportsImages: Bool) {
        if let pendingPrompt {
            draft = Self.mergeDraft(draft, with: pendingPrompt)
            pendingAttachments.append(
                contentsOf: pendingPromptAttachments.filter {
                    supportsImages || $0.kind == .text
                })
        }
        pendingPrompt = nil
        pendingPromptAttachments = []
    }

    /// Cancels an in-flight download/load and returns any queued first prompt
    /// to the composer instead of stranding the user on the download screen.
    func cancelModelLoad() {
        loadTask?.cancel()
        loadTask = nil
        currentLoadID = nil
        if let running = engineLoadTask {
            engineLoadTask = nil
            running.cancel()
            // The load may have finished just before the cancel: weights that
            // nobody asked for any more must not stay in memory.
            loadCleanupTask = Task { [engine, previous = loadCleanupTask] in
                await previous?.value
                _ = await running.result
                await engine.unload()
            }
        }
        isPreparingModel = false
        restorePendingPromptToDraft(supportsImages: variant.supportsImages)
        switch phase {
        case .downloading, .loading:
            phase = .idle
        default:
            break
        }
    }

    static func storedVariant(defaults: UserDefaults = .standard) -> ModelVariant {
        #if DEBUG
            if let id = ProcessInfo.processInfo.environment["LAMOMLX_VARIANT_ID"],
                let variant = ModelCatalog.variant(withID: id)
            {
                return variant
            }
        #endif
        let id = defaults.string(forKey: variantDefaultsKey)
        return ModelCatalog.variant(withID: id) ?? ModelCatalog.defaultVariant
    }

    // MARK: - Model lifecycle

    func load() async {
        switch phase {
        case .idle, .failed:
            break
        default:
            return
        }

        // Two downloaders on one repository would fight over the same
        // files; other models may download alongside.
        guard ModelActivity.libraryDownloadID != variant.id else {
            phase = .failed(String(localized: "Эта модель сейчас скачивается в настройках. Дождитесь окончания."))
            return
        }
        offersDownloadResume = false
        settingsNeedApply = false
        downloadCompleted = false
        let loadID = UUID()
        currentLoadID = loadID
        phase = .downloading(0)

        if let loadCleanupTask {
            await loadCleanupTask.value
            guard currentLoadID == loadID else { return }
            self.loadCleanupTask = nil
        }

        // A first message downloads the checkpoint; fail early and say why
        // instead of filling the disk halfway. The phase is set first, so a
        // second load cannot slip in during the check.
        // The system model has nothing to download; its engine says when it
        // cannot answer.
        let checked = variant
        let (isCached, shortfall) = await Task.detached(priority: .userInitiated) {
            () -> (Bool, Int?) in
            checked.isSystem || ModelLibrary.isCached(checked)
                ? (true, nil) : (false, ModelLibrary.downloadShortfall(for: checked))
        }.value
        guard currentLoadID == loadID else { return }
        if let shortfall {
            phase = .failed(
                String(
                    localized:
                        "Не хватает места, чтобы скачать \(checked.title): нужно ещё ≈ \(ByteSizeFormatter.file(shortfall)). Удалите ненужные модели в «Настройки → Хранилище» или освободите место на устройстве."
                ))
            return
        }

        if !isCached {
            let consent = DownloadConsent.shared
            let decision = await consent.ask(title: checked.title, bytes: checked.weightsBytes)
            guard currentLoadID == loadID else { return }
            guard decision != .cancel else {
                cancelModelLoad()
                return
            }
            consent.apply(decision, to: checked.id)
        }

        #if targetEnvironment(simulator)
            guard variant.isSystem else {
                phase = .failed(
                    String(localized: "MLX не работает в симуляторе iOS: ему нужен Metal GPU реального устройства. Запустите приложение на iPhone, iPad или Mac.")
                )
                return
            }
        #endif

        if variant.isSystem {
            // Its window is known only once the system has prepared it.
            settings = variant.adaptedSettings(settings)
            phase = .loading
        }
        hasStartedDownload = !variant.isSystem

        ModelActivity.isEngineLoading = true
        ModelActivity.engineLoadingID = variant.id
        defer {
            // A newer load may already own these flags.
            if currentLoadID == nil || currentLoadID == loadID {
                ModelActivity.isEngineLoading = false
                ModelActivity.engineLoadingID = nil
            }
        }

        do {
            try await loadEngine(loadID)
            guard currentLoadID == loadID else { return }
            phase = .ready
            draftState = await engine.draftState()
            ModelUsageLog.record(variant.id, defaults: defaults)
            sessionDirty = false
            applySettingsIfNeeded()
        } catch {
            guard currentLoadID == loadID else { return }
            currentLoadID = nil
            if error is CancellationError || Task.isCancelled {
                phase = .idle
            } else {
                AppLog.model.error("Loading failed: \(error, privacy: .public)")
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// The engine's part of a load, in a task of its own: `cancelModelLoad()`
    /// can stop it whoever called `load()`, and wait for it to unwind.
    private func loadEngine(_ loadID: UUID) async throws {
        let engine = engine
        let variant = variant
        let settings = sessionSettings(settings)
        let history = modelTurns(from: messages)
        let toolsEnabled = networkToolsEnabled
        let autoReadLinks = autoReadLinksEnabled
        let search = searchConfiguration
        let work = Task {
            await engine.setAutoReadLinksEnabled(autoReadLinks)
            await engine.setSearchConfiguration(search)
            try await engine.load(
                model: variant, settings: settings, history: history,
                toolsEnabled: toolsEnabled,
                progress: { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.currentLoadID == loadID else { return }
                        self.updateDownloadProgress(fraction)
                    }
                })
            guard Task.isCancelled else { return }
            await engine.unload()
            throw CancellationError()
        }
        engineLoadTask = work
        defer { if currentLoadID == loadID { engineLoadTask = nil } }
        try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    func retry() {
        guard case .failed = phase else { return }
        phase = .idle
        if pendingPrompt != nil {
            isPreparingModel = true
        }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            await self?.loadAndSendPending()
        }
    }

    /// Rebuilds the session context from visible text only. Recorded reasoning
    /// is not replayed: model templates strip old thoughts anyway.
    static func conversationTurns(from messages: [ChatMessage]) -> [ConversationTurn] {
        messages.compactMap { message in
            guard !message.text.isEmpty || !message.attachments.isEmpty else {
                return nil
            }
            return ConversationTurn(
                role: message.role == .user ? .user : .assistant,
                text: ChatAttachmentPrompt.compose(
                    message.text, with: message.attachments),
                images: message.visionImages.map(\.data),
                sources: message.role == .assistant
                    ? uniqueSources(from: message.toolActivities)
                    : []
            )
        }
    }

    private static func uniqueSources(
        from activities: [ToolActivity]
    ) -> [ToolSource] {
        var seen = Set<String>()
        return activities
            .flatMap { $0.sources ?? [] }
            .filter { seen.insert($0.canonicalKey).inserted }
    }

    func updateDownloadProgress(_ fraction: Double) {
        switch phase {
        case .downloading(let current):
            if fraction >= 1 {
                downloadCompleted = true
                phase = .loading
            } else {
                let clamped = min(max(fraction, 0), 0.99)
                guard clamped - current >= 0.01 else { return }
                phase = .downloading(clamped)
            }
        default:
            break
        }
    }
}
