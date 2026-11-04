import Foundation

extension ChatModel {
    /// Persists the values immediately. The live session is rebuilt when
    /// Settings closes, or after the answer currently being written finishes.
    func updateSettings(_ newSettings: GenerationSettings) {
        let sanitized = newSettings.sanitized()
        guard sanitized != settings else { return }
        settings = sanitized
        sanitized.save()
        settingsNeedApply = true
    }

    /// Applies pending generation parameters without reloading model weights.
    func applySettingsIfNeeded() {
        guard settingsNeedApply, isReady, !isGenerating, !isBusy,
            settingsApplyTask == nil
        else { return }

        settingsApplyTask = Task { [weak self] in
            guard let self else { return }

            let attempted = settings
            var succeeded = false

            defer {
                settingsApplyTask = nil
                // A second edit may have landed while the session was rebuilding.
                // Do not retry if the task was cancelled by unloading the model.
                if succeeded, settingsNeedApply, !Task.isCancelled {
                    applySettingsIfNeeded()
                }
            }

            do {
                try await engine.apply(
                    settings: attempted,
                    history: Self.conversationTurns(from: messages)
                )
                succeeded = true
                sessionDirty = false
                if settings == attempted {
                    settingsNeedApply = false
                }
            } catch {
                // Keep the flag; the next load or completed answer can retry.
                #if DEBUG
                    print("SETTINGS: failed to apply: \(error)")
                #endif
            }
        }
    }
}
