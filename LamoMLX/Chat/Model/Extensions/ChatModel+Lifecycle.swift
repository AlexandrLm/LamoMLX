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
        offersDownloadResume = false
        phase = .idle
    }

    func applyVariant(_ newVariant: ModelVariant) {
        // Switching from a failed first load should not leave a prompt queued
        // for the old checkpoint. Put it back into the composer instead.
        if let pendingPrompt, draft.isEmpty {
            draft = pendingPrompt
        }
        pendingPrompt = nil
        isPreparingModel = false

        variant = newVariant
        UserDefaults.standard.set(newVariant.id, forKey: Self.variantDefaultsKey)
    }

    static func storedVariant() -> ModelVariant {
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

        offersDownloadResume = false
        settingsNeedApply = false
        phase = .downloading(0)

        #if targetEnvironment(simulator)
            phase = .failed(
                "MLX не работает в симуляторе iOS: ему нужен Metal GPU реального устройства. Запустите приложение на iPhone, iPad или Mac."
            )
        #else
            hasStartedDownload = true

            #if os(iOS)
                // A one-gigabyte download should survive the screen locking.
                UIApplication.shared.isIdleTimerDisabled = true
                defer { UIApplication.shared.isIdleTimerDisabled = false }
            #endif

            do {
                try await engine.load(
                    modelID: variant.id,
                    settings: settings,
                    history: Self.conversationTurns(from: messages),
                    progress: { [weak self] fraction in
                        Task { @MainActor [weak self] in
                            self?.updateDownloadProgress(fraction)
                        }
                    }
                )
                phase = .ready
                applySettingsIfNeeded()
            } catch {
                phase = .failed(error.localizedDescription)
            }
        #endif
    }

    func retry() {
        guard case .failed = phase else { return }
        phase = .idle
        if pendingPrompt != nil {
            isPreparingModel = true
        }
        Task { await loadAndSendPending() }
    }

    func unload() async {
        stop()
        await generationTask?.value
        settingsApplyTask?.cancel()
        await settingsApplyTask?.value
        settingsApplyTask = nil
        settingsNeedApply = false
        pendingPrompt = nil
        isPreparingModel = false
        await engine.unload()
        messages.removeAll()
        expandedReasoningIDs.removeAll()
        lastTurnEnergy = nil
        offersDownloadResume = false
        phase = .idle
    }

    /// Rebuilds the session context from visible text only. Recorded reasoning
    /// is not replayed: model templates strip old thoughts anyway.
    static func conversationTurns(from messages: [ChatMessage]) -> [ConversationTurn] {
        messages.compactMap { message in
            guard !message.text.isEmpty else { return nil }
            return ConversationTurn(
                role: message.role == .user ? .user : .assistant,
                text: message.text
            )
        }
    }

    func persistConversation() {
        historyStore.save(
            messages.compactMap { message in
                guard !message.isStreaming, !message.text.isEmpty else { return nil }
                return StoredChatMessage(
                    role: message.role == .user ? "user" : "assistant",
                    text: message.text,
                    reasoning: message.reasoning
                )
            }
        )
    }

    func updateDownloadProgress(_ fraction: Double) {
        switch phase {
        case .downloading:
            phase = fraction >= 1 ? .loading : .downloading(fraction)
        default:
            break
        }
    }
}
