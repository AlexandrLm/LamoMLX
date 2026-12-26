import Foundation

import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM
import os

extension InferenceEngine {
    // MARK: - Loading

    /// A load that the background cut short is repeated on return: the files
    /// are already here, only reading them onto the GPU failed.
    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        while true {
            let suspensions = GPUWorkGate.shared.suspensionCount
            do {
                return try await loadOnce(
                    model: model, settings: settings, history: history,
                    toolsEnabled: toolsEnabled, progress: progress)
            } catch let error as MLXError
                where GPUWorkGate.shared.suspensionCount != suspensions
            {
                AppLog.model.notice("Load crossed the background: \(error, privacy: .public)")
                await GPUWorkGate.shared.waitUntilResumed()
                try Task.checkCancellation()
            }
        }
    }

    private func loadOnce(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        await ModelRuntimeSupport.registerIfNeeded()
        if let loadedModelID {
            guard loadedModelID == model.id else {
                throw InferenceError.alreadyLoaded
            }
            // Same weights: rebuild the session with the new parameters and
            // history instead of returning as if they had been applied.
            self.toolsEnabled = toolsEnabled
            contextTokens = settings.contextTokens
            try await apply(settings: settings, history: history)
            return
        }
        #if os(iOS)
            try validateLoadMemory(model: model, settings: settings)
        #endif
        self.toolsEnabled = toolsEnabled
        contextTokens = settings.contextTokens

        // The default buffer pool is sized for the whole GPU; see the policy.
        MLXMemoryPolicy.apply()

        #if DEBUG
            // A developer build can point the vision smoke test at an already
            // downloaded checkpoint instead of the Hugging Face cache.
            if model.supportsImages,
                let directory = ProcessInfo.processInfo.environment["LAMOMLX_VL_MODEL_DIR"],
                !directory.isEmpty
            {
                let container = try await VLMModelFactory.shared.loadContainer(
                    from: URL(fileURLWithPath: directory),
                    using: HuggingFaceTokenizerLoader())
                #if os(iOS)
                    try validateLoadedMemory(model: model, settings: settings)
                #endif
                self.container = container
                self.session = makeSession(
                    container: container, settings: settings, history: history,
                    variant: model,
                    additionalContext: model.chatTemplateContext(thinking: settings.thinkingEnabled))
                self.sessionSettings = settings
                self.loadedModelID = model.id
                return
            }
        #endif

        let configuration = ModelConfiguration(
            id: model.id,
            revision: model.revision ?? "main",
            defaultPrompt: "Hello!"
        )
        let reportProgress: @Sendable (Progress) -> Void = { update in
            progress(min(max(update.fractionCompleted, 0), 1))
        }

        let container: ModelContainer
        if model.supportsImages {
            container = try await VLMModelFactory.shared.loadContainer(
                from: ForegroundDownloader(),
                using: HuggingFaceTokenizerLoader(),
                configuration: configuration,
                progress: .download(reportProgress)
            )
        } else {
            container = try await loadModelContainer(
                from: ForegroundDownloader(),
                using: HuggingFaceTokenizerLoader(),
                configuration: configuration,
                progress: .download(reportProgress)
            )
        }
        #if os(iOS)
            try validateLoadedMemory(model: model, settings: settings)
            Memory.clearCache()
        #endif
        await prepareDraft(settings: settings, variant: model, container: container)
        self.container = container
        self.session = makeSession(
            container: container, settings: settings, history: history,
            variant: model,
            additionalContext: model.chatTemplateContext(thinking: settings.thinkingEnabled))
        self.sessionSettings = settings
        self.loadedModelID = model.id
    }

    /// Rebuilds the session with new sampling parameters. The model weights
    /// stay loaded; only the KV cache and chat history are replaced.
    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {
        // A stop is cooperative: the stream may still be unwinding when the UI
        // asks for a rebuild, so wait instead of failing with `.busy`.
        await waitUntilIdle()
        guard let container else { throw InferenceError.notLoaded }
        // Reading a drafter takes a moment; hold the engine so an answer
        // cannot start on the session that is about to be replaced.
        isGenerating = true
        defer { finishGeneration() }
        await prepareDraft(settings: settings, variant: loadedVariant, container: container)
        contextTokens = settings.contextTokens
        session = makeSession(
            container: container, settings: settings, history: history,
            variant: loadedVariant,
            additionalContext: loadedVariant?.chatTemplateContext(thinking: settings.thinkingEnabled))
        sessionSettings = settings
    }

    /// Applies a settings toggle without reloading the weights. The flag is
    /// always updated; the live session is only touched when no stream owns it.
    /// The next generation re-applies `session.tools` from the flag anyway.
    func setToolsEnabled(_ enabled: Bool) async {
        toolsEnabled = enabled
        refreshSessionTools()
    }

    private func refreshSessionTools() {
        guard !isGenerating else { return }
        session?.tools = PromptComposition.toolSchemas(
            network: toolsEnabled, search: searchConfiguration.active)
    }

    func setAutoReadLinksEnabled(_ enabled: Bool) async {
        autoReadLinksEnabled = enabled
    }

    func setSearchConfiguration(_ configuration: SearchConfiguration) async {
        searchConfiguration = configuration.sanitized
        refreshSessionTools()
    }

    func makeSession(
        container: ModelContainer,
        settings: GenerationSettings,
        history: [ConversationTurn],
        variant: ModelVariant?,
        additionalContext: [String: any Sendable]? = nil
    ) -> ChatSession {
        let draft = draft
        return ChatSession(
            draft?.target ?? container,
            instructions: PromptComposition.instructions(settings),
            history: PromptComposition.history(history),
            speculativeDecoding: draft?.speculation,
            generateParameters: makeParameters(
                settings, variant: variant, draft: draft?.model),
            // Let the processor's smart resize pick the reference grid. A fixed
            // square would upscale small photos and discard resolution from
            // wide ones; `maxPixels` keeps four attachments inside 8K tokens.
            processing: UserInput.Processing(
                maxPixels: PromptComposition.imageMaxPixels),
            additionalContext: additionalContext,
            tools: PromptComposition.toolSchemas(
                network: toolsEnabled, search: searchConfiguration.active)
        )
    }

    #if DEBUG
        /// Realized cache of the chat session, for smoke tests: strategy,
        /// layers by state, tokens and resident bytes.
        func kvCacheReport() async -> String? {
            guard let session, let status = try? await session.cacheStatus() else { return nil }
            let megabytes = Double(status.memoryBytes) / 1_048_576
            return String(
                format: "%@ · compressed %d, pending %d, skipped %d · %d tokens · %.0f MB",
                status.requestedStrategy?.description ?? "default",
                status.compressedLayerCount, status.pendingLayerCount,
                status.skippedLayerCount, status.processedTokenCount ?? 0, megabytes)
        }
    #endif

    /// Catalog entry for the checkpoint that owns the live session.
    var loadedVariant: ModelVariant? {
        guard let loadedModelID else { return nil }
        return ModelCatalog.variants.first { $0.id == loadedModelID }
    }

    /// Keep an automatically read page under roughly a quarter of a small
    /// context; the exact tradeoff is characters, not tokens.
    var autoLinkCharacterLimit: Int { Self.autoLinkCharacterLimit(contextTokens: contextTokens) }

    nonisolated static func autoLinkCharacterLimit(contextTokens: Int) -> Int {
        max(1_000, min(3_500, contextTokens * 2 / 3))
    }

    /// Room for the text of the found pages. A model may search again, so one
    /// search takes no more than a sixth of a small window.
    var searchCharacterLimit: Int { Self.searchCharacterLimit(contextTokens: contextTokens) }

    nonisolated static func searchCharacterLimit(contextTokens: Int) -> Int {
        max(1_200, min(6_000, contextTokens * 2 / 5))
    }

    /// Maps the MLX completion report into the app's own value type so the
    /// protocol and UI stay independent of MLX.
    nonisolated static func inferenceInfo(
        from info: GenerateCompletionInfo
    ) -> InferenceInfo {
        InferenceInfo(
            tokensPerSecond: info.tokensPerSecond,
            generatedTokens: info.generationTokenCount,
            stopReason: {
                switch info.stopReason {
                case .stop, .steered: return .stop
                case .length: return .length
                case .cancelled, .interrupted: return .cancelled
                }
            }(),
            promptTokens: info.promptTokenCount,
            cachedPromptTokens: info.cachedPromptTokenCount,
            promptSeconds: info.promptTime,
            generationSeconds: info.generateTime,
            draft: info.speculativeDecodingTelemetry.map {
                DraftStatistics(
                    passes: $0.targetModelCallCount,
                    tokens: $0.emittedTokenCount,
                    draftedTokens: $0.draftTokenCount,
                    acceptedTokens: $0.acceptedDraftTokenCount)
            }
        )
    }

    /// TurboQuant `turbo8v3` that converts the cache only past
    /// `KVCompression.startTokens`. No capacity: MLX would turn a capped
    /// cache into an uncompressible `RotatingKVCache`; the chat keeps its
    /// window itself through `ChatContextPlanner`.
    nonisolated static let longContextKVCache: KVCacheConfiguration? = {
        guard
            let turbo = try? TurboQuantKVCacheConfiguration(
                keyPrecision: .affineEightBit,
                valuePrecision: .threeBit,
                compressionStart: KVCompression.startTokens)
        else { return nil }
        return KVCacheConfiguration(
            strategy: .turboQuant(turbo),
            compatibility: .requireAtLeastOneLayer)
    }()

    nonisolated static let repetitionContextSize = 64

    func makeParameters(
        _ settings: GenerationSettings, variant: ModelVariant?, draft: DraftModel?
    ) -> GenerateParameters {
        // `LFM3DraftTarget` applies the penalty itself. A penalty of one does
        // nothing, but would still make the verifier check drafts one by one.
        let penalizesItself = draft.map { $0.architecture != .mtp } ?? false
        let repetitionPenalty =
            penalizesItself || (draft != nil && settings.repetitionPenalty == 1)
            ? nil : settings.repetitionPenalty
        // Reasoning and the answer share this budget, so leave room for a
        // long thought plus a full reply.
        var parameters: GenerateParameters
        if variant?.usesKVCompression(settings) == true, let kvCache = Self.longContextKVCache {
            parameters = GenerateParameters(
                maxTokens: settings.maxTokens,
                kvCache: kvCache,
                temperature: settings.temperature,
                topP: settings.topP,
                topK: settings.topK,
                repetitionPenalty: repetitionPenalty,
                repetitionContextSize: Self.repetitionContextSize
            )
        } else {
            parameters = GenerateParameters(
                maxTokens: settings.maxTokens,
                // A capped cache is a ring that a rejected draft cannot be
                // cut from in place: every pass would copy the whole window.
                // `ChatContextPlanner` keeps the chat inside it either way.
                maxKVSize: draft != nil ? nil : settings.contextTokens,
                temperature: settings.temperature,
                topP: settings.topP,
                topK: settings.topK,
                repetitionPenalty: repetitionPenalty,
                repetitionContextSize: Self.repetitionContextSize
            )
        }
        #if os(iOS)
            // Smaller prefill chunks halve peak activation memory during the
            // first forward on a phone.
            parameters.prefill.stepSize = 256
        #endif
        return parameters
    }

    #if os(iOS)
        /// Refuses a model that cannot fit into the process memory budget, so
        /// the app shows an error instead of being killed by Jetsam.
        private func validateLoadMemory(
            model: ModelVariant, settings: GenerationSettings
        ) throws {
            let required = GenerationMemoryBudget.requiredBytes(
                weightsBytes: model.weightsBytes,
                geometry: model.geometry,
                contextTokens: settings.contextTokens
            )
            if let available = GenerationMemoryBudget.availableBytes {
                if available < required {
                    throw InferenceError.insufficientMemory
                }
            } else if !model.fitsInMemory(contextTokens: settings.contextTokens) {
                throw InferenceError.insufficientMemory
            }
        }

        /// Checks the real remaining budget after the weights are resident:
        /// the KV cache and working memory must still fit, not only the load.
        private func validateLoadedMemory(
            model: ModelVariant, settings: GenerationSettings
        ) throws {
            let kv = model.geometry.kvCacheBytes(
                contextTokens: settings.contextTokens)
            let required = kv + GenerationMemoryBudget.runtimeReserveBytes
            if let available = GenerationMemoryBudget.availableBytes,
                available < required
            {
                Memory.clearCache()
                throw InferenceError.insufficientMemory
            }
        }
    #endif
}
