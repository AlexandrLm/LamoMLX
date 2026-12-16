import Foundation

import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM

extension InferenceEngine {
    // MARK: - Loading

    func load(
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

        // The default buffer pool is sized for a desktop GPU. Phones have far
        // less headroom, so keep the reusable buffer cache small.
        #if os(iOS)
            Memory.cacheLimit = 20 * 1024 * 1024
        #endif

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
                    additionalContext: model.chatTemplateContext)
                self.sessionSettings = settings
                self.loadedModelID = model.id
                return
            }
        #endif

        let configuration = ModelConfiguration(
            id: model.id,
            defaultPrompt: "Hello!"
        )
        let reportProgress: @Sendable (Progress) -> Void = { update in
            progress(min(max(update.fractionCompleted, 0), 1))
        }

        let container: ModelContainer
        if model.supportsImages {
            container = try await VLMModelFactory.shared.loadContainer(
                from: HubDownloader(),
                using: HuggingFaceTokenizerLoader(),
                configuration: configuration,
                progress: .download(reportProgress)
            )
        } else {
            container = try await loadModelContainer(
                from: HubDownloader(),
                using: HuggingFaceTokenizerLoader(),
                configuration: configuration,
                progress: .download(reportProgress)
            )
        }
        #if os(iOS)
            try validateLoadedMemory(model: model, settings: settings)
            Memory.clearCache()
        #endif
        self.container = container
        self.session = makeSession(
            container: container, settings: settings, history: history,
            additionalContext: model.chatTemplateContext)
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
        contextTokens = settings.contextTokens
        session = makeSession(
            container: container, settings: settings, history: history,
            additionalContext: loadedVariant?.chatTemplateContext)
        sessionSettings = settings
    }

    /// Applies a settings toggle without reloading the weights. The flag is
    /// always updated; the live session is only touched when no stream owns it.
    /// The next generation re-applies `session.tools` from the flag anyway.
    func setToolsEnabled(_ enabled: Bool) async {
        toolsEnabled = enabled
        guard !isGenerating else { return }
        // The memory schema is bound per stream, so this temporary state only
        // needs the network half; the next generation re-applies the full set.
        session?.tools = PromptComposition.toolSchemas(
            network: enabled, memory: false)
    }

    func setAutoReadLinksEnabled(_ enabled: Bool) async {
        autoReadLinksEnabled = enabled
    }

    func setSearchConfiguration(_ configuration: SearchConfiguration) async {
        searchConfiguration = configuration.sanitized
    }

    func makeSession(
        container: ModelContainer,
        settings: GenerationSettings,
        history: [ConversationTurn],
        additionalContext: [String: any Sendable]? = nil
    ) -> ChatSession {
        ChatSession(
            container,
            instructions: PromptComposition.instructions(settings),
            history: PromptComposition.history(history),
            generateParameters: makeParameters(settings),
            // Let the processor's smart resize pick the reference grid. A fixed
            // square would upscale small photos and discard resolution from
            // wide ones; `maxPixels` keeps four attachments inside 8K tokens.
            processing: UserInput.Processing(
                maxPixels: PromptComposition.imageMaxPixels),
            additionalContext: additionalContext,
            tools: PromptComposition.toolSchemas(
                network: toolsEnabled, memory: false)
        )
    }

    /// Catalog entry for the checkpoint that owns the live session.
    var loadedVariant: ModelVariant? {
        guard let loadedModelID else { return nil }
        return ModelCatalog.variants.first { $0.id == loadedModelID }
    }

    /// Keep an automatically read page under roughly a quarter of a small
    /// context; the exact tradeoff is characters, not tokens.
    var autoLinkCharacterLimit: Int {
        max(1_000, min(3_500, contextTokens * 2 / 3))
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
            }()
        )
    }

    private func makeParameters(_ settings: GenerationSettings) -> GenerateParameters {
        // Reasoning and the answer share this budget, so leave room for a
        // long thought plus a full reply.
        var parameters = GenerateParameters(
            maxTokens: settings.maxTokens,
            maxKVSize: settings.contextTokens,
            temperature: settings.temperature,
            topP: settings.topP,
            topK: settings.topK,
            repetitionPenalty: settings.repetitionPenalty,
            repetitionContextSize: 64
        )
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
