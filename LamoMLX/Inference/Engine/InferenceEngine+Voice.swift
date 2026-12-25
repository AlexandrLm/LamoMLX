import Foundation

import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM
import os

extension InferenceEngine {
    // MARK: - Voice turns

    nonisolated func stream(
        voice request: VoiceRequest
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        Self.gatedStream { work, continuation in
            try await self.generateVoice(request, work: work, into: continuation)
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
        let schemas = voiceTools(request)
        let toolBudget = AgentToolPolicy.makeBudget()
        let loopGuard = AgentToolLoopGuard()
        let searchConfig = searchConfiguration

        let key = request.sessionKey
        let history = PromptComposition.history(request.history)
        let turnSession: ChatSession
        if let base = voiceSession, voiceSessionKey == key {
            turnSession = await base.fork(history: history)
        } else {
            turnSession = makeVoiceSession(request, on: container)
        }
        turnSession.tools = schemas
        if toolsEnabled {
            turnSession.toolDispatch = Self.networkToolDispatch(
                loopGuard: loopGuard,
                toolBudget: toolBudget,
                searchConfig: searchConfig,
                // A caller is waiting in silence: less text, less waiting.
                search: WebSearchTool.Request(
                    question: request.prompt, characterLimit: 1_800,
                    readingTime: .milliseconds(2_500)),
                networkToolsEnabled: true,
                continuation: continuation)
        } else {
            turnSession.toolDispatch = nil
        }

        try await turnSession.streamUntilSettled(to: request.prompt) { generation in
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
            voiceSession = turnSession
            voiceSessionKey = key
        }
    }

    private func voiceTools(_ request: VoiceRequest) -> [ToolSpec]? {
        PromptComposition.toolSchemas(
            network: request.toolsEnabled, search: searchConfiguration.active)
    }

    private func makeVoiceSession(
        _ request: VoiceRequest, on container: ModelContainer
    ) -> ChatSession {
        ChatSession(
            container,
            instructions: request.instructions.isEmpty ? nil : request.instructions,
            history: PromptComposition.history(request.history),
            generateParameters: Self.voiceParameters(request),
            processing: UserInput.Processing(maxPixels: PromptComposition.imageMaxPixels),
            additionalContext: templateContext(thinking: request.thinking),
            tools: voiceTools(request))
    }

    /// Reads the rules and the tools before the first question: with them in
    /// the cache the first answer comes as fast as the next ones.
    func prepareVoice(_ request: VoiceRequest) async {
        do {
            try await GPUWorkGate.shared.perform { work in
                try await self.warmVoiceSession(request, work: work)
            }
        } catch {
            AppLog.voice.info("Voice session is not warm: \(error, privacy: .public)")
        }
    }

    private func warmVoiceSession(_ request: VoiceRequest, work: GPUWorkGate.Work) async throws {
        interruptUtilityCompletion()
        await waitUntilIdle()
        guard !Task.isCancelled, let container, voiceSessionKey != request.sessionKey
        else { return }
        isGenerating = true
        defer { finishGeneration() }
        let warm = makeVoiceSession(request, on: container)
        warm.generateParameters.maxTokens = 1
        try await warm.streamUntilSettled(to: "Hi") { _ in try work.check() }
        guard !Task.isCancelled else { return }
        warm.generateParameters = Self.voiceParameters(request)
        voiceSession = warm
        voiceSessionKey = request.sessionKey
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
