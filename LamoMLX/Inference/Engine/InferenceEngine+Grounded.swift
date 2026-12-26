import Foundation

import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM

extension InferenceEngine {
    // MARK: - Notebook turns

    nonisolated func stream(
        grounded request: GroundedRequest
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        Self.gatedStream { work, continuation in
            try await self.generateGrounded(request, work: work, into: continuation)
        }
    }

    /// A notebook turn runs in its own `ChatSession` on the loaded weights.
    ///
    /// Each turn forks the previous notebook session with the compact history.
    /// The fork keeps the part of the cache its prompt starts with — the rules,
    /// and in full mode the sources — and prefills only the rest. Recurrent
    /// layers (Qwen3.5, LFM3) return to a checkpoint instead of being trimmed;
    /// the library decides when that is possible and re-prefills otherwise.
    private func generateGrounded(
        _ request: GroundedRequest,
        work: GPUWorkGate.Work,
        into continuation: AsyncThrowingStream<InferenceEvent, Error>.Continuation
    ) async throws {
        interruptUtilityCompletion()
        await waitUntilIdle()
        guard !Task.isCancelled else { return }
        guard let container else { throw InferenceError.notLoaded }

        #if os(iOS)
            if let available = GenerationMemoryBudget.availableBytes,
                available < GenerationMemoryBudget.minimumSendBytes
            {
                throw InferenceError.insufficientMemory
            }
        #endif

        isGenerating = true
        defer { finishGeneration() }

        // Only one conversation keeps a realized KV cache at a time. The chat
        // session falls back to its transcript and re-prefills on its next
        // turn; on a phone that is the difference between fitting and Jetsam.
        if let session {
            try? await session.evict()
        }
        if voiceSession != nil {
            voiceSession = nil
            voiceSessionKey = nil
        }
        #if os(iOS)
            Memory.clearCache()
        #endif

        let key = request.sessionKey
        let history = PromptComposition.history(request.history)
        let turnSession: ChatSession
        if let base = groundedSession, groundedSessionKey == key,
            request.images.isEmpty
        {
            turnSession = await base.fork(history: history)
        } else {
            turnSession = ChatSession(
                container,
                instructions: request.instructions.isEmpty ? nil : request.instructions,
                history: history,
                generateParameters: Self.groundedParameters(request),
                processing: UserInput.Processing(
                    maxPixels: PromptComposition.imageMaxPixels),
                additionalContext: templateContext(thinking: request.thinking),
                tools: [])
        }
        turnSession.toolDispatch = nil

        let images = PromptComposition.images(from: request.images)
        try await turnSession.streamUntilSettled(
            to: request.prompt, images: images
        ) { generation in
            try work.check()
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
        // A cancelled turn left a half-written answer in this session.
        // Keep the old base: its cache still matches the next prompt prefix.
        if !Task.isCancelled {
            groundedSession = turnSession
            groundedSessionKey = key
        }
    }

    /// Drops the notebook session and its cache, for example when the user
    /// leaves the notebook or switches it.
    func resetGroundedSession() async {
        await waitUntilIdle()
        groundedSession = nil
        groundedSessionKey = nil
        Memory.clearCache()
    }

    // MARK: - Utility completions

    /// A throwaway session with reasoning disabled. Used for section summaries
    /// and source guides; an interactive turn preempts it.
    func complete(_ request: UtilityRequest) async throws -> String {
        try await GPUWorkGate.shared.perform { work in
            try await self.runCompletion(request, work: work)
        }
    }

    private func runCompletion(
        _ request: UtilityRequest, work: GPUWorkGate.Work
    ) async throws -> String {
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

        var parameters = GenerateParameters(
            maxTokens: max(1, request.maxTokens),
            maxKVSize: max(1_024, request.contextTokens),
            temperature: 0,
            topP: 1,
            topK: 1,
            repetitionPenalty: 1.05,
            repetitionContextSize: 64)
        #if os(iOS)
            parameters.prefill.stepSize = 256
        #endif
        let utility = ChatSession(
            container,
            instructions: request.instructions,
            history: request.examples.map { $0.role == .user ? .user($0.text) : .assistant($0.text) },
            generateParameters: parameters,
            additionalContext: templateContext(thinking: false),
            tools: [])

        var output = ""
        try await utility.streamUntilSettled(to: request.prompt) { event in
            guard ticket > interruptedBeforeUtilityGeneration else { throw CancellationError() }
            try work.check()
            if case .chunk(let chunk) = event {
                output += chunk
            }
        }
        try Task.checkCancellation()
        return Self.strippingReasoning(output)
    }

    // MARK: - Helpers

    /// The family's template arguments with the reasoning switch for this
    /// turn. Families without a reasoning channel get nothing.
    /// The flag is always explicit: LFM3's template defaults
    /// `enable_thinking` to true, so leaving it out made a 1.7B model spend
    /// the whole answer budget reasoning on overview questions. Templates
    /// without the variable ignore it.
    func templateContext(thinking: Bool) -> [String: any Sendable]? {
        var context = loadedVariant?.chatTemplateContext ?? [:]
        context["enable_thinking"] = thinking
        return context
    }

    nonisolated static func groundedParameters(
        _ request: GroundedRequest
    ) -> GenerateParameters {
        var parameters = GenerateParameters(
            maxTokens: max(64, request.maxTokens),
            maxKVSize: max(2_048, request.contextTokens),
            temperature: request.sampling.temperature,
            topP: request.sampling.topP,
            topK: request.sampling.topK,
            repetitionPenalty: request.sampling.repetitionPenalty,
            repetitionContextSize: 64)
        #if os(iOS)
            parameters.prefill.stepSize = 256
        #endif
        return parameters
    }

    /// Some templates still emit an empty `<think></think>` pair with reasoning
    /// off, and a few small models open one anyway. Utility output is stored
    /// as text, so drop any reasoning span that leaked into the chunks.
    nonisolated static func strippingReasoning(_ text: String) -> String {
        var result = text
        while let open = result.range(of: "<think>") {
            if let close = result.range(of: "</think>", range: open.upperBound..<result.endIndex) {
                result.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                result.removeSubrange(open.lowerBound..<result.endIndex)
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
