import Foundation

#if os(iOS)
    import UIKit
#endif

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

    /// Drops the in-memory checkpoint and returns to the welcome screen. The
    /// transcript stays in memory and on disk, so the next model can continue
    /// the same conversation.
    func releaseModel() async {
        guard isReady, !isGenerating, !isBusy else { return }
        await engine.unload()
        memory.recoverFromLowMemoryIfPossible()
        offersDownloadResume = false
        phase = .idle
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

        variant = newVariant
        UserDefaults.standard.set(newVariant.id, forKey: Self.variantDefaultsKey)

        // The context budget follows the checkpoint: MiniCPM5 stops at 131K,
        // and switching back from a larger preset must not keep an impossible
        // value in the settings draft.
        let adapted = newVariant.adaptedSettings(settings)
        if adapted != settings {
            settings = adapted
            settings.save()
        }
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
        isPreparingModel = false
        restorePendingPromptToDraft(supportsImages: variant.supportsImages)
        switch phase {
        case .downloading, .loading:
            phase = .idle
        default:
            break
        }
    }

    static func storedVariant() -> ModelVariant {
        #if DEBUG
            if let id = ProcessInfo.processInfo.environment["LAMOMLX_VARIANT_ID"],
                let variant = ModelCatalog.variants.first(where: { $0.id == id })
            {
                return variant
            }
        #endif
        let id = UserDefaults.standard.string(forKey: variantDefaultsKey)
        return ModelCatalog.variants.first { $0.id == id } ?? ModelCatalog.defaultVariant
    }

    // MARK: - Model lifecycle

    func load() async {
        switch phase {
        case .idle, .failed:
            break
        default:
            return
        }

        guard ModelActivity.libraryDownloadID == nil else {
            phase = .failed(String(localized: "Сейчас скачивается модель из настроек. Дождитесь окончания."))
            return
        }
        guard !BenchmarkRunner.isHoldingMemory else {
            phase = .failed(String(localized: "Идёт бенчмарк. Дождитесь его окончания."))
            return
        }

        offersDownloadResume = false
        settingsNeedApply = false
        downloadCompleted = false
        phase = .downloading(0)

        #if targetEnvironment(simulator)
            phase = .failed(
                String(localized: "MLX не работает в симуляторе iOS: ему нужен Metal GPU реального устройства. Запустите приложение на iPhone, iPad или Mac.")
            )
        #else
            hasStartedDownload = true

            #if os(iOS)
                // A one-gigabyte download should survive the screen locking.
                UIApplication.shared.isIdleTimerDisabled = true
                defer { UIApplication.shared.isIdleTimerDisabled = false }
            #endif

            ModelActivity.isEngineLoading = true
            defer { ModelActivity.isEngineLoading = false }

            do {
                await engine.setAutoReadLinksEnabled(autoReadLinksEnabled)
                await engine.setSearchConfiguration(searchConfiguration)
                try await engine.load(
                    model: variant,
                    settings: settings,
                    history: Self.conversationTurns(from: messages),
                    toolsEnabled: networkToolsEnabled,
                    progress: { [weak self] fraction in
                        Task { @MainActor [weak self] in
                            self?.updateDownloadProgress(fraction)
                        }
                    }
                )
                if Task.isCancelled {
                    await engine.unload()
                    phase = .idle
                    return
                }
                phase = .ready
                sessionDirty = false
                applySettingsIfNeeded()
                memory.handleEngineReady()
            } catch is CancellationError {
                phase = .idle
            } catch {
                if Task.isCancelled {
                    phase = .idle
                } else {
                    phase = .failed(error.localizedDescription)
                }
            }
        #endif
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
