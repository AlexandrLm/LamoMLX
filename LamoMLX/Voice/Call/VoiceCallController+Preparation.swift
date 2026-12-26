import Foundation

extension VoiceCallController {
    /// Loads everything a call needs. The three models load side by side, so
    /// the wait is as long as the slowest of them.
    func prepare(token: UUID) async throws {
        guard await audio.requestPermission() else { throw VoiceCallError.microphoneDenied }
        guard isCurrent(token) else { return }

        // The voice package downloads by itself and cannot wait for Wi-Fi.
        let missing = recognizer.transcriber == nil
            ? VoiceModel.allCases.filter { !$0.isDownloaded } : []
        if !missing.isEmpty {
            let decision = await DownloadConsent.shared.ask(
                title: missing.map(\.title).joined(separator: ", "),
                bytes: missing.reduce(0) { $0 + $1.approximateBytes }, canWait: false)
            guard isCurrent(token) else { return }
            guard decision == .now else { throw VoiceCallError.downloadDeclined }
        }

        downloads = Dictionary(uniqueKeysWithValues: missing.map { ($0, 0) })
        async let model: Void = ensureModelReady(token: token)
        async let ears: Void = prepareEars(token: token)
        async let mouth: Void = prepareMouth(token: token)
        try await model
        // The spoken rules are read before the first question is asked.
        if isCurrent(token) { await chat.engine.prepareVoice(request(for: "", history: [])) }
        try await ears
        try await mouth
        guard isCurrent(token) else { return }
        preparationDetail = nil
        preparationProgress = nil
    }

    private func prepareEars(token: UUID) async throws {
        try await recognizer.prepare(languageCode: preferences.language?.code) { [weak self] in
            self?.report(.speechRecognition, $0, token: token)
        }
    }

    private func prepareMouth(token: UUID) async throws {
        let language = VoiceRecognizer.resolvedLanguageTag(for: preferences.language?.code)
        try await speaker.prepare(language: language) { [weak self] in
            self?.report(.synthesis, $0, token: token)
        }
    }

    /// One number for everything that is being downloaded.
    private func report(_ model: VoiceModel, _ fraction: Double, token: UUID) {
        guard isCurrent(token), phase == .preparing, let last = downloads[model] else { return }
        downloads[model] = max(last, min(max(fraction, 0), 1))
        let total = downloads.keys.reduce(0) { $0 + $1.approximateBytes }
        let done = downloads.reduce(0) { $0 + $1.value * Double($1.key.approximateBytes) }
        let value = done / Double(max(total, 1))
        preparationProgress = value
        preparationDetail =
            String(localized: "Загрузка голосовых моделей…") + " \(Int((value * 100).rounded()))%"
    }

    /// Makes sure the engine holds the voice base model: the installed
    /// LFM3-1.7B checkpoint, or the already loaded model when no LFM3 is on
    /// device. Remembers the previous chat model for `end()`.
    private func ensureModelReady(token: UUID) async throws {
        if chat.isGenerating || chat.isBusy { throw VoiceCallError.modelBusy }
        var installed = ModelCatalog.variants.filter { ModelLibrary.isCached($0) }
        // A caller cannot read an error about an unsupported language.
        let language = preferences.language.map { Locale(identifier: $0.code) } ?? .interface
        if SystemModel.isAvailable, SystemModel.speaks(language) { installed.append(.system) }
        guard
            let target = VoiceModelSelector.select(
                current: chat.variant,
                currentIsReady: chat.isReady,
                installed: installed)
        else {
            throw VoiceCallError.noModel
        }

        if target != chat.variant {
            if restoreVariant == nil {
                restoreVariant = chat.variant
                restoreWasReady = chat.isReady
            }
            await chat.activateVariant(target)
            guard isCurrent(token) else { return }
        }

        // A failed previous attempt (or restored state) starts from idle so
        // `load()` runs again instead of returning early.
        if chat.phase.isFailure {
            chat.phase = .idle
        }
        if !chat.isReady, !chat.isBusy {
            await chat.load()
            guard isCurrent(token) else { return }
        }
        if case .failed(let message) = chat.phase {
            throw VoiceCallError.modelFailed(message)
        }
        guard chat.isReady else { throw VoiceCallError.modelMissing }
    }

    func restoreModelIfNeeded() {
        guard let previous = restoreVariant else { return }
        restoreVariant = nil
        let wasReady = restoreWasReady
        restoreWasReady = false
        guard chat.variant != previous else { return }
        Task { [chat] in
            if wasReady {
                await chat.activateVariant(previous)
                if !chat.isReady, !chat.phase.isFailure {
                    await chat.load()
                }
            } else {
                await chat.releaseModel()
                if chat.phase.isFailure { chat.phase = .idle }
                chat.applyVariant(previous)
            }
        }
    }
}
