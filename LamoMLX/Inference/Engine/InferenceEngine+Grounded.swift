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
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.generateGrounded(request, into: continuation)
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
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
        into continuation: AsyncThrowingStream<InferenceEvent, Error>.Continuation
    ) async {
        interruptUtilityCompletion()
        await waitUntilIdle()
        guard !Task.isCancelled else {
            continuation.finish()
            return
        }
        guard let container else {
            continuation.finish(throwing: InferenceError.notLoaded)
            return
        }

        #if os(iOS)
            if let available = GenerationMemoryBudget.availableBytes,
                available < GenerationMemoryBudget.minimumSendBytes
            {
                continuation.finish(throwing: InferenceError.insufficientMemory)
                return
            }
        #endif

        isGenerating = true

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
        do {
            for try await generation in turnSession.streamDetails(
                to: request.prompt, images: images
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
            // A cancelled turn left a half-written answer in this session.
            // Keep the old base: its cache still matches the next prompt prefix.
            if !Task.isCancelled {
                groundedSession = turnSession
                groundedSessionKey = key
            }
            finishGeneration()
            continuation.finish()
        } catch {
            finishGeneration()
            continuation.finish(throwing: error)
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
            instructions: nil,
            history: [],
            generateParameters: parameters,
            additionalContext: templateContext(thinking: false),
            tools: [])

        var output = ""
        for try await event in utility.streamDetails(to: request.prompt, images: []) {
            if Task.isCancelled || ticket <= interruptedBeforeUtilityGeneration {
                throw CancellationError()
            }
            if case .chunk(let chunk) = event {
                output += chunk
            }
        }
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
