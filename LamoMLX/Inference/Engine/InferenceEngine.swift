import Foundation

import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM

/// Owns the MLX container and chat session. All generation runs inside this
/// actor, so the UI never shares mutable model state with decoding work.
actor InferenceEngine: InferenceEngineProtocol {
    private var container: ModelContainer?
    private(set) var session: ChatSession?
    /// The checkpoint the live session was built from, so a second `load`
    /// cannot silently keep an older model.
    private var loadedModelID: String?
    /// Settings the live session was built from. `clear` rebuilds the session
    /// instead of sending a non-Sendable `ChatSession` off the actor.
    private var sessionSettings: GenerationSettings?
    private var isGenerating = false
    /// A utility completion (memory extraction) currently owns the container.
    /// An interactive stream uses this flag to preempt it instead of waiting
    /// behind up to 256 background tokens.
    private var isCompleting = false
    private var interruptedUtility = false
    /// Benchmark sessions opt out of network tools and automatic link reading.
    private var toolsEnabled = true
    private var autoReadLinksEnabled = true
    private var searchConfiguration = SearchConfiguration.defaults
    /// Current context budget, used to keep an automatically read page from
    /// crowding out the answer on small-context devices.
    private var contextTokens = ModelCatalog.defaultContextTokens
    /// Callers waiting for the active stream to unwind before touching the
    /// session; `ChatSession` is not thread-safe.
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    // MARK: - Loading

    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {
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
        self.toolsEnabled = toolsEnabled
        contextTokens = settings.contextTokens

        // The default buffer pool is sized for a desktop GPU. Phones have far
        // less headroom, so keep the reusable buffer cache small.
        #if os(iOS)
            Memory.cacheLimit = 64 * 1024 * 1024
        #endif

        #if DEBUG
            // A developer build can point the vision smoke test at an already
            // downloaded checkpoint instead of the Hugging Face cache.
            if model.supportsImages,
                let directory = ProcessInfo.processInfo.environment["LAMOMLX_VL_MODEL_DIR"],
                !directory.isEmpty
            {
                let container = try await LFM3VLFactory.shared.loadContainer(
                    from: URL(fileURLWithPath: directory),
                    using: HuggingFaceTokenizerLoader())
                self.container = container
                self.session = makeSession(
                    container: container, settings: settings, history: history)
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
            container = try await LFM3VLFactory.shared.loadContainer(
                from: HubDownloader(),
                using: HuggingFaceTokenizerLoader(),
                configuration: configuration,
                progressHandler: reportProgress
            )
        } else {
            container = try await loadModelContainer(
                from: HubDownloader(),
                using: HuggingFaceTokenizerLoader(),
                configuration: configuration,
                progressHandler: reportProgress
            )
        }
        self.container = container
        self.session = makeSession(container: container, settings: settings, history: history)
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
        session = makeSession(container: container, settings: settings, history: history)
        sessionSettings = settings
    }

    /// Applies a settings toggle without reloading the weights. The flag is
    /// always updated; the live session is only touched when no stream owns it.
    /// The next generation re-applies `session.tools` from the flag anyway.
    func setToolsEnabled(_ enabled: Bool) async {
        toolsEnabled = enabled
        guard !isGenerating else { return }
        session?.tools = PromptComposition.toolSchemas(enabled: enabled)
    }

    func setAutoReadLinksEnabled(_ enabled: Bool) async {
        autoReadLinksEnabled = enabled
    }

    func setSearchConfiguration(_ configuration: SearchConfiguration) async {
        searchConfiguration = configuration.sanitized
    }

    private func makeSession(
        container: ModelContainer,
        settings: GenerationSettings,
        history: [ConversationTurn]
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
            tools: PromptComposition.toolSchemas(enabled: toolsEnabled)
        )
    }

    /// Keep an automatically read page under roughly a quarter of a small
    /// context; the exact tradeoff is characters, not tokens.
    private var autoLinkCharacterLimit: Int {
        max(1_000, min(3_500, contextTokens * 2 / 3))
    }

    /// Maps the MLX completion report into the app's own value type so the
    /// protocol and UI stay independent of MLX.
    nonisolated private static func inferenceInfo(
        from info: GenerateCompletionInfo
    ) -> InferenceInfo {
        InferenceInfo(
            tokensPerSecond: info.tokensPerSecond,
            generatedTokens: info.generationTokenCount,
            stopReason: {
                switch info.stopReason {
                case .stop: return .stop
                case .length: return .length
                case .cancelled: return .cancelled
                }
            }()
        )
    }

    private func makeParameters(_ settings: GenerationSettings) -> GenerateParameters {
        // Reasoning and the answer share this budget, so leave room for a
        // long thought plus a full reply.
        GenerateParameters(
            maxTokens: settings.maxTokens,
            maxKVSize: settings.contextTokens,
            temperature: settings.temperature,
            topP: settings.topP,
            topK: settings.topK,
            repetitionPenalty: settings.repetitionPenalty,
            repetitionContextSize: 64
        )
    }

    // MARK: - Generation

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(turn: PromptComposition.Turn(text: prompt), images: images)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(turn: turn, images: images, memorySearch: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(turn: turn, images: images, memorySearch: memorySearch, runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?,
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.generate(
                    turn: turn,
                    images: images,
                    memorySearch: memorySearch,
                    runtime: runtime,
                    into: continuation)
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    private func generate(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?,
        runtime: AgentRuntimeSession?,
        into continuation: AsyncThrowingStream<InferenceEvent, Error>.Continuation
    ) async {
        // A user request has priority over memory extraction. Set the flag
        // before waiting so a running utility completion can unwind.
        interruptUtilityCompletion()
        // Wait for a previous stream that is still unwinding instead of racing
        // it for the session.
        await waitUntilIdle()
        guard !Task.isCancelled else {
            continuation.finish()
            return
        }
        guard let session else {
            continuation.finish(throwing: InferenceError.notLoaded)
            return
        }

        isGenerating = true

        let toolBudget = AgentToolPolicy.makeBudget()
        let loopGuard = AgentToolLoopGuard()
        let searchConfig = searchConfiguration
        let isCodeTurn = runtime != nil
        session.tools =
            runtime?.profile.toolSet.schemas
            ?? PromptComposition.toolSchemas(enabled: toolsEnabled)
        if let runtime {
            // File tools own their budget and must not be cached by the network
            // loop guard: local reads are cheap and a patch invalidates a read.
            session.toolDispatch = Self.runtimeToolDispatch(
                runtime: runtime, continuation: continuation)
        } else if toolsEnabled {
            session.toolDispatch = { call in
                let activityID = UUID()
                let detail = AgentTools.detail(for: call)
                let signature = AgentTools.signature(for: call)
                let trace = AgentToolTrace.begin(
                    name: call.function.name,
                    arguments: AgentTools.traceArguments(for: call))

                // The same call in one answer is usually a small model looping.
                // Return the first outcome and tell it to move on instead of
                // repeating the network request.
                if let cached = await loopGuard.cached(for: signature) {
                    let repeats = await loopGuard.noteRepeat(for: signature)
                    let allowed = await toolBudget.consume(
                        call.function.name, repeated: true)
                    let repeatDetail: String
                    if !allowed {
                        repeatDetail = String(localized: "лимит вызовов на этот ответ")
                    } else if repeats > 1 {
                        repeatDetail = String(localized: "повторный вызов отклонён")
                    } else if cached.result == nil {
                        repeatDetail = String(localized: "\(detail) · ошибка уже получена")
                    } else {
                        repeatDetail = String(localized: "\(detail) · из кэша")
                    }
                    let state: ToolActivity.State =
                        cached.result != nil && allowed ? .finished : .failed
                    _ = continuation.yield(
                        .tool(
                            ToolActivity(
                                id: activityID,
                                name: call.function.name,
                                detail: ToolSupport.shortened(
                                    repeatDetail, limit: 110),
                                state: state,
                                sources: cached.result?.sources
                            )
                        )
                    )

                    let outcome: AgentToolTrace.Outcome =
                        !allowed ? .budget : (repeats > 1 ? .rejected : .cached)
                    AgentToolTrace.finish(
                        trace,
                        outcome: outcome,
                        result: cached.result?.text,
                        error: cached.error)

                    guard allowed, repeats <= 1 else {
                        return
                            "STOP. This tool was already called with the same arguments. "
                            + "Do not repeat it; answer the user using the data already received."
                    }

                    if let result = cached.result {
                        return
                            result.promptText
                            + "\n\n[This call already ran; its result is above. "
                            + "Do not repeat it — use this data.]"
                    }
                    return
                        "The tool already ran and returned an error: "
                        + "\(cached.error ?? "unknown error"). "
                        + "Repeating it is useless; answer without it."
                }

                _ = continuation.yield(
                    .tool(
                        ToolActivity(
                            id: activityID,
                            name: call.function.name,
                            detail: detail,
                            state: .running
                        )
                    )
                )

                guard await toolBudget.consume(call.function.name) else {
                    AgentToolTrace.finish(trace, outcome: .budget)
                    _ = continuation.yield(
                        .tool(
                            ToolActivity(
                                id: activityID,
                                name: call.function.name,
                                detail: String(localized: "лимит вызовов на этот ответ"),
                                state: .failed
                            )
                        )
                    )
                    return "The tool budget for this answer is exhausted. Answer the user without new calls."
                }

                do {
                    let result = try await AgentTools.execute(
                        call,
                        configuration: searchConfig,
                        memorySearch: memorySearch)
                    AgentToolTrace.finish(trace, outcome: .ok, result: result.text)
                    await loopGuard.record(signature, result: result)
                    let finishedDetail = result.detailSuffix.map {
                        ToolSupport.shortened("\(detail) · \($0)", limit: 110)
                    } ?? detail
                    _ = continuation.yield(
                        .tool(
                            ToolActivity(
                                id: activityID,
                                name: call.function.name,
                                detail: finishedDetail,
                                state: .finished,
                                sources: result.sources.isEmpty ? nil : result.sources
                            )
                        )
                    )
                    return result.promptText
                } catch {
                    AgentToolTrace.finish(
                        trace, outcome: .error, error: error.localizedDescription)
                    await loopGuard.recordFailure(
                        signature, error: error.localizedDescription)
                    _ = continuation.yield(
                        .tool(
                            ToolActivity(
                                id: activityID,
                                name: call.function.name,
                                detail: error.localizedDescription,
                                state: .failed
                            )
                        )
                    )
                    return "Tool failed: \(error.localizedDescription)"
                }
            }
        } else {
            session.toolDispatch = nil
        }

        // The page fails or succeeds into the same slot before the question;
        // it never lands after the request. Scan only the typed text, not the
        // attachment or memory blocks, so their URLs are not auto-read.
        var externalLink: PromptComposition.LinkContent?
        if !isCodeTurn, toolsEnabled, autoReadLinksEnabled,
            let link = AgentTools.firstURL(in: turn.text)
        {
            let activityID = UUID()
            let detail = String(link.absoluteString.prefix(110))
            let limit = autoLinkCharacterLimit
            let signature = AgentTools.signature(
                forOpenLink: link.absoluteString)
            let trace = AgentToolTrace.begin(
                name: AgentToolName.openLink.rawValue,
                arguments: ["url": link.absoluteString])
            _ = continuation.yield(
                .tool(
                    ToolActivity(
                        id: activityID,
                        name: AgentToolName.openLink.rawValue,
                        detail: detail,
                        state: .running
                    )
                )
            )

            do {
                let page = try await AgentTools.linkPage(
                    for: link,
                    timeout: 10
                )
                let source = ToolSource(
                    title: page.title.isEmpty ? page.url : page.title,
                    url: page.url
                )
                let pageText = page.formatted(maxCharacters: limit)
                AgentToolTrace.finish(trace, outcome: .ok, result: pageText)
                _ = continuation.yield(
                    .tool(
                        ToolActivity(
                            id: activityID,
                            name: AgentToolName.openLink.rawValue,
                            detail: detail,
                            state: .finished,
                            sources: [source]
                        )
                    )
                )
                await loopGuard.record(
                    signature,
                    result: AgentTools.ToolExecutionResult(
                        text: pageText,
                        sources: [source],
                        detailSuffix: nil,
                        trust: .externalData
                    )
                )
                externalLink = .page(pageText)
            } catch {
                AgentToolTrace.finish(
                    trace, outcome: .error, error: error.localizedDescription)
                await loopGuard.recordFailure(
                    signature, error: error.localizedDescription)
                _ = continuation.yield(
                    .tool(
                        ToolActivity(
                            id: activityID,
                            name: AgentToolName.openLink.rawValue,
                            detail: error.localizedDescription,
                            state: .failed
                        )
                    )
                )
                externalLink = .failure(error.localizedDescription)
            }

            if Task.isCancelled {
                finishGeneration()
                continuation.finish()
                return
            }
        }

        let effectivePrompt = turn.prompt(
            externalLink: externalLink,
            memoryToolAvailable: !isCodeTurn && toolsEnabled && memorySearch != nil)
        let userImages = PromptComposition.images(from: images)

        do {
            for try await generation in session.streamDetails(
                to: effectivePrompt, images: userImages
            ) {
                if Task.isCancelled { break }

                switch generation {
                case .reasoning(let chunk):
                    continuation.yield(.reasoning(chunk))
                case .chunk(let chunk):
                    continuation.yield(.text(chunk))
                case .info(let info):
                    continuation.yield(.info(Self.inferenceInfo(from: info)))
                default:
                    break
                }
            }
            // Clear the engine's busy state before the consumer learns that the
            // stream ended; otherwise the next send/apply races with cleanup.
            finishGeneration()
            continuation.finish()
        } catch {
            finishGeneration()
            continuation.finish(throwing: error)
        }
    }

    /// Dispatches file tools for a code turn. There is no network loop guard
    /// here: `AgentRunContext` enforces the per-turn budget, and every call is
    /// executed against the staging copy.
    nonisolated private static func runtimeToolDispatch(
        runtime: AgentRuntimeSession,
        continuation: AsyncThrowingStream<InferenceEvent, Error>.Continuation
    ) -> @concurrent @Sendable (ToolCall) async throws -> String {
        { call in
            let activityID = UUID()
            let detail = AgentFileToolSet.detail(for: call)
            let trace = AgentToolTrace.begin(
                name: call.function.name,
                arguments: AgentFileToolSet.traceArguments(for: call))

            _ = continuation.yield(
                .tool(
                    ToolActivity(
                        id: activityID,
                        name: call.function.name,
                        detail: detail,
                        state: .running
                    )
                )
            )

            let outcome = await runtime.profile.toolSet.execute(
                call, context: runtime.context)

            let finishedDetail: String
            if let suffix = outcome.detailSuffix, !suffix.isEmpty,
                suffix != detail
            {
                finishedDetail = ToolSupport.shortened(
                    "\(detail) · \(suffix)", limit: 110)
            } else {
                finishedDetail = detail
            }

            _ = continuation.yield(
                .tool(
                    ToolActivity(
                        id: activityID,
                        name: call.function.name,
                        detail: finishedDetail,
                        state: outcome.isError ? .failed : .finished,
                        sources: outcome.sources.isEmpty ? nil : outcome.sources
                    )
                )
            )

            if outcome.isError {
                AgentToolTrace.finish(
                    trace, outcome: .error, error: outcome.text)
            } else {
                AgentToolTrace.finish(
                    trace, outcome: .ok, result: outcome.text)
            }
            return outcome.text
        }
    }

    /// Suspends until the active stream has fully unwound. Must be called
    /// before rebuilding, clearing or dropping the session.
    private func waitUntilIdle() async {
        while isGenerating {
            await withCheckedContinuation { continuation in
                idleWaiters.append(continuation)
            }
        }
    }

    /// A separate `ChatSession` on the same container: extraction can never
    /// leak into the user's transcript or overwrite its KV cache.
    func complete(prompt: String, maxTokens: Int) async throws -> String {
        // Keep `isCompleting` set while waiting for an earlier stream too, so a
        // new user message can cancel this background work before it starts.
        isCompleting = true
        interruptedUtility = false
        defer { isCompleting = false }
        await waitUntilIdle()
        guard !Task.isCancelled, !interruptedUtility else {
            throw CancellationError()
        }
        guard let container else { throw InferenceError.notLoaded }

        isGenerating = true
        defer { finishGeneration() }

        let parameters = GenerateParameters(
            maxTokens: max(1, maxTokens),
            maxKVSize: 2_048,
            temperature: 0,
            topP: 1,
            topK: 1,
            repetitionPenalty: 1,
            repetitionContextSize: 20)
        let utility = ChatSession(
            container,
            instructions: nil,
            history: [],
            generateParameters: parameters,
            tools: [])

        var output = ""
        for try await event in utility.streamDetails(to: prompt, images: []) {
            if Task.isCancelled || interruptedUtility {
                throw CancellationError()
            }
            if case .chunk(let chunk) = event {
                output += chunk
            }
        }
        return output
    }

    /// Called by the interactive path. It only marks a running utility job; the
    /// completion loop checks the flag at the next chunk boundary.
    private func interruptUtilityCompletion() {
        guard isCompleting else { return }
        interruptedUtility = true
    }

    private func finishGeneration() {
        isGenerating = false
        session?.toolDispatch = nil
        let waiters = idleWaiters
        idleWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    // MARK: - Session lifecycle

    func clear() async {
        // Waiting keeps a clear from being silently skipped mid-generation.
        await waitUntilIdle()
        guard session != nil, let container, let settings = sessionSettings else {
            return
        }
        // Rebuilding replaces the KV cache and history while keeping the
        // loaded weights. Calling `await session.clear()` would send a
        // non-Sendable `ChatSession` outside the actor, and actor reentrancy
        // during that await could touch it concurrently.
        session = makeSession(container: container, settings: settings, history: [])
    }

    func unload() async {
        // Dropping the session while decoding would corrupt MLX state.
        await waitUntilIdle()
        session = nil
        sessionSettings = nil
        container = nil
        loadedModelID = nil
        // MLX keeps a pool of GPU buffers outside Swift's object graph; dropping
        // the session and container is not enough to return that memory.
        Memory.clearCache()
    }
}
