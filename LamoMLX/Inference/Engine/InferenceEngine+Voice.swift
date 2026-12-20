import Foundation

import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM

extension InferenceEngine {
    // MARK: - Voice turns

    nonisolated func stream(
        voice request: VoiceRequest
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.generateVoice(request, into: continuation)
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    /// A voice turn runs in its own `ChatSession` on the loaded weights.
    ///
    /// Each turn forks the previous voice session with the compact call
    /// history: the spoken rules and earlier turns stay in the cached KV
    /// prefix, so only the new question is prefilled. Network tools use the
    /// same dispatcher, budget and loop guard as chat turns. The chat and
    /// notebook sessions drop their realized cache instead; they rebuild it
    /// from their transcripts on the next turn.
    private func generateVoice(
        _ request: VoiceRequest,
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

        if let session {
            try? await session.evict()
        }
        if groundedSession != nil {
            groundedSession = nil
            groundedSessionKey = nil
        }
        #if os(iOS)
            Memory.clearCache()
        #endif

        let toolsEnabled = request.toolsEnabled
        let schemas = toolsEnabled ? PromptComposition.toolSchemas(network: true) : []
        let toolBudget = AgentToolPolicy.makeBudget()
        let loopGuard = AgentToolLoopGuard()
        let searchConfig = searchConfiguration

        let key = request.sessionKey
        let history = PromptComposition.history(request.history)
        let turnSession: ChatSession
        if let base = voiceSession, voiceSessionKey == key {
            turnSession = await base.fork(history: history)
        } else {
            turnSession = ChatSession(
                container,
                instructions: request.instructions.isEmpty ? nil : request.instructions,
                history: history,
                generateParameters: Self.voiceParameters(request),
                processing: UserInput.Processing(
                    maxPixels: PromptComposition.imageMaxPixels),
                additionalContext: templateContext(thinking: request.thinking),
                tools: schemas)
        }
        turnSession.tools = schemas
        if toolsEnabled {
            turnSession.toolDispatch = Self.networkToolDispatch(
                loopGuard: loopGuard,
                toolBudget: toolBudget,
                searchConfig: searchConfig,
                networkToolsEnabled: true,
                continuation: continuation)
        } else {
            turnSession.toolDispatch = nil
        }

        do {
            for try await generation in turnSession.streamDetails(
                to: request.prompt, images: []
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
                voiceSession = turnSession
                voiceSessionKey = key
            }
            finishGeneration()
            continuation.finish()
        } catch {
            finishGeneration()
            continuation.finish(throwing: error)
        }
    }

    /// Drops the voice session and its KV cache when the call ends.
    func resetVoiceSession() async {
        await waitUntilIdle()
        voiceSession = nil
        voiceSessionKey = nil
        Memory.clearCache()
    }

    nonisolated static func voiceParameters(
        _ request: VoiceRequest
    ) -> GenerateParameters {
        var parameters = GenerateParameters(
            maxTokens: max(32, request.maxTokens),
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
}
