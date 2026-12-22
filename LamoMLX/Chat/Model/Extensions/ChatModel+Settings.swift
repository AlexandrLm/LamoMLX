import Foundation
import os

extension ChatModel {
    /// Persists the values immediately. The live session is rebuilt when
    /// Settings closes, or after the answer currently being written finishes.
    func updateSettings(_ newSettings: GenerationSettings) {
        let sanitized = variant.clampedSettings(newSettings.sanitized())
        guard sanitized != settings else { return }
        settings = sanitized
        settingsNeedApply = true
        scheduleSettingsSave()
    }

    /// Coalesces keystrokes and slider ticks into one write.
    private func scheduleSettingsSave() {
        settingsSaveTask?.cancel()
        settingsSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.persistSettings()
            self.settingsSaveTask = nil
        }
    }

    /// Writes the latest draft before the screen closes so a quick dismissal
    /// cannot lose the last edit.
    func flushSettingsSave() {
        settingsSaveTask?.cancel()
        settingsSaveTask = nil
        persistSettings()
    }

    /// The active settings and the copy remembered for the model's family.
    func persistSettings() {
        settings.save()
        FamilySettingsStore.save(settings, familyID: variant.familyID)
    }

    /// Turns reasoning on or off for the next answers of this model family.
    func setThinkingEnabled(_ enabled: Bool) {
        var next = settings
        next.thinkingEnabled = enabled
        updateSettings(next)
        applySettingsIfNeeded()
    }

    // MARK: - Network tools

    func setNetworkToolsEnabled(_ enabled: Bool) {
        guard enabled != networkToolsEnabled else { return }
        networkToolsEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.toolsEnabledDefaultsKey)
        let engine = engine
        enqueueNetworkSettings { await engine.setToolsEnabled(enabled) }
    }

    func setAutoReadLinksEnabled(_ enabled: Bool) {
        guard enabled != autoReadLinksEnabled else { return }
        autoReadLinksEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.autoReadLinksDefaultsKey)
        let engine = engine
        enqueueNetworkSettings { await engine.setAutoReadLinksEnabled(enabled) }
    }

    func updateSearchConfiguration(_ configuration: SearchConfiguration) {
        let sanitized = configuration.sanitized
        guard sanitized != searchConfiguration else { return }
        searchConfiguration = sanitized
        sanitized.save()
        let engine = engine
        enqueueNetworkSettings { await engine.setSearchConfiguration(sanitized) }
    }

    /// Serializes network setting changes so a quick sequence of toggles cannot
    /// reach the actor out of order.
    private func enqueueNetworkSettings(
        _ operation: @escaping @Sendable () async -> Void
    ) {
        let previous = networkSettingsTask
        networkSettingsTask = Task {
            await previous?.value
            await operation()
        }
    }

    /// Applies pending generation parameters without reloading model weights.
    func applySettingsIfNeeded() {
        guard settingsNeedApply, isReady, !isGenerating, !isBusy,
            settingsApplyTask == nil
        else { return }

        settingsApplyTask = Task { [weak self] in
            guard let self else { return }

            let attempted = settings
            let attemptedDraft = draftSelection[variant.familyID]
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
                    settings: sessionSettings(attempted),
                    history: modelTurns(from: messages)
                )
                succeeded = true
                sessionDirty = false
                draftState = await engine.draftState()
                if settings == attempted, draftSelection[variant.familyID] == attemptedDraft {
                    settingsNeedApply = false
                }
            } catch {
                // Keep the flag; the next load or completed answer can retry.
                AppLog.settings.error(
                    "Failed to apply settings: \(error, privacy: .public)")
            }
        }
    }
}
