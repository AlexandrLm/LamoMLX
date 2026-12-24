import Foundation

import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM

extension InferenceEngine {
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
        stream(turn: turn, images: images, runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        Self.gatedStream { work, continuation in
            try await self.generate(
                turn: turn,
                images: images,
                runtime: runtime,
                work: work,
                into: continuation)
        }
    }

    /// A stream whose producer runs behind `GPUWorkGate`. The producer throws
    /// or returns; closing the stream is done here, after the engine has
    /// cleared its busy state.
    nonisolated static func gatedStream(
        _ produce:
            @escaping @Sendable (
                GPUWorkGate.Work, AsyncThrowingStream<InferenceEvent, Error>.Continuation
            ) async throws -> Void
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await GPUWorkGate.shared.perform { work in
                        try await produce(work, continuation)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    private func generate(
        turn: PromptComposition.Turn,
        images: [Data],
        runtime: AgentRuntimeSession?,
        work: GPUWorkGate.Work,
        into continuation: AsyncThrowingStream<InferenceEvent, Error>.Continuation
    ) async throws {
        // A user request has priority over a utility completion. Set the flag
        // before waiting so a running utility completion can unwind.
        interruptUtilityCompletion()
        // Wait for a previous stream that is still unwinding instead of racing
        // it for the session.
        await waitUntilIdle()
        guard !Task.isCancelled else { return }
        guard let session else { throw InferenceError.notLoaded }

        #if os(iOS)
            if let available = GenerationMemoryBudget.availableBytes,
                available < GenerationMemoryBudget.minimumSendBytes
            {
                throw InferenceError.insufficientMemory
            }
            Memory.clearCache()
        #endif

        isGenerating = true
        // Runs before the stream is closed, so the next send or apply never
        // races with the cleanup.
        defer { finishGeneration() }

        // The notebook and voice sessions hold their own KV caches; a chat
        // turn needs the memory more. They re-prefill on their next turn.
        if groundedSession != nil || voiceSession != nil {
            groundedSession = nil
            groundedSessionKey = nil
            voiceSession = nil
            voiceSessionKey = nil
            Memory.clearCache()
        }

        let toolBudget = AgentToolPolicy.makeBudget()
        let loopGuard = AgentToolLoopGuard()
        let searchConfig = searchConfiguration
        let networkToolsEnabled = toolsEnabled
        let isCodeTurn = runtime != nil
        session.tools =
            runtime?.profile.toolSet.schemas
            ?? PromptComposition.toolSchemas(
                network: networkToolsEnabled, search: searchConfig.isConfigured)
        if let runtime {
            // File tools own their budget and must not be cached by the network
            // loop guard: local reads are cheap and a patch invalidates a read.
            session.toolDispatch = Self.runtimeToolDispatch(
                runtime: runtime, continuation: continuation)
        } else if networkToolsEnabled {
            session.toolDispatch = Self.networkToolDispatch(
                loopGuard: loopGuard,
                toolBudget: toolBudget,
                searchConfig: searchConfig,
                networkToolsEnabled: networkToolsEnabled,
                continuation: continuation)
        } else {
            session.toolDispatch = nil
        }

        // The page fails or succeeds into the same slot before the question;
        // it never lands after the request. Scan only the typed text, not the
        // attachment or memory blocks, so their URLs are not auto-read.
        var externalLink: PromptComposition.LinkContent?
        if !isCodeTurn, networkToolsEnabled, autoReadLinksEnabled,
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

            if Task.isCancelled { return }
        }

        let effectivePrompt = turn.prompt(externalLink: externalLink)
        let userImages = PromptComposition.images(from: images)

        try await session.streamUntilSettled(
            to: effectivePrompt, images: userImages
        ) { generation in
            try work.check()

            switch generation {
            case .reasoning(let chunk):
                continuation.yield(.reasoning(chunk))
            case .chunk(let chunk):
                continuation.yield(.text(chunk))
            case .info(let info):
                continuation.yield(
                    .info(
                        Self.inferenceInfo(from: info)
                            .counting(restored: draft?.checkpoint.restoredTokenCount ?? 0)))
            default:
                break
            }
        }
    }

    /// Network tool dispatcher shared by chat and voice turns. Enforces the
    /// per-answer tool budget and the loop guard, runs the tool, and reports
    /// `ToolActivity` events while returning the framed tool output to the
    /// model.
    nonisolated static func networkToolDispatch(
        loopGuard: AgentToolLoopGuard,
        toolBudget: AgentToolBudget,
        searchConfig: SearchConfiguration,
        networkToolsEnabled: Bool,
        continuation: AsyncThrowingStream<InferenceEvent, Error>.Continuation
    ) -> @Sendable (ToolCall) async throws -> String {
        { call in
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
                    networkToolsEnabled: networkToolsEnabled)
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
    func waitUntilIdle() async {
        while isGenerating {
            await withCheckedContinuation { continuation in
                idleWaiters.append(continuation)
            }
        }
    }

    /// A separate `ChatSession` on the same container: a utility completion
    /// can never leak into the user's transcript or overwrite its KV cache.
    func complete(prompt: String, maxTokens: Int) async throws -> String {
        try await GPUWorkGate.shared.perform { work in
            try await self.runCompletion(prompt: prompt, maxTokens: maxTokens, work: work)
        }
    }

    private func runCompletion(
        prompt: String, maxTokens: Int, work: GPUWorkGate.Work
    ) async throws -> String {
        // Record this completion's ticket before waiting so an interactive turn
        // arriving mid-wait preempts it without affecting later jobs.
        utilityGeneration &+= 1
        let ticket = utilityGeneration
        activeUtilityCount += 1
        defer { activeUtilityCount = max(0, activeUtilityCount - 1) }

        await waitUntilIdle()
        guard !Task.isCancelled, ticket > interruptedBeforeUtilityGeneration else {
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
        try await utility.streamUntilSettled(to: prompt) { event in
            guard ticket > interruptedBeforeUtilityGeneration else { throw CancellationError() }
            try work.check()
            if case .chunk(let chunk) = event {
                output += chunk
            }
        }
        try Task.checkCancellation()
        return output
    }

    /// Called by the interactive path. Marks every currently active or waiting
    /// utility job for cancellation at its next await or chunk boundary.
    func interruptUtilityCompletion() {
        guard activeUtilityCount > 0 else { return }
        interruptedBeforeUtilityGeneration = utilityGeneration
    }

    func finishGeneration() {
        isGenerating = false
        session?.toolDispatch = nil
        let waiters = idleWaiters
        idleWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }
}
