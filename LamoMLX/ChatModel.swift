import Foundation
import HuggingFace
import MLX
import MLXLLM
import MLXLMCommon
import Observation
import Tokenizers

#if os(iOS)
    import UIKit
#endif

/// One message in the conversation shown by the UI.
struct ChatMessage: Identifiable, Equatable, Sendable {
    enum Role: Sendable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    var text: String
    /// Private reasoning the model produced before its answer, if any.
    var reasoning: String
    var isStreaming: Bool
    /// The model ran out of its token budget while still reasoning, so the
    /// answer never started. The UI offers a retry instead of an empty bubble.
    var endedWithoutAnswer: Bool
    /// Generation speed reported by the engine at the end of the turn.
    var tokensPerSecond: Double?

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        reasoning: String = "",
        isStreaming: Bool = false,
        endedWithoutAnswer: Bool = false,
        tokensPerSecond: Double? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.isStreaming = isStreaming
        self.endedWithoutAnswer = endedWithoutAnswer
        self.tokensPerSecond = tokensPerSecond
    }
}

/// Owns the MLX model, the chat session and the transcript.
@MainActor
@Observable
final class ChatModel {
    enum Phase: Equatable {
        case idle
        case downloading(Double)
        case loading
        case ready
        case failed(String)
    }

    static let modelID = "LiquidAI/LFM3-1.7B-MLX-4bit"
    static let appTitle = "LFM3 Chat"
    static let shortName = "LFM3"
    static let modelTitle = "LFM3 1.7B · 4-bit MLX"
    static let approximateSize = "≈ 1 ГБ"
    static let systemPrompt =
        "Ты — полезный ассистент. Отвечай на языке пользователя, по умолчанию по-русски. Отвечай кратко и по делу."

    private(set) var phase: Phase = .idle
    private(set) var messages: [ChatMessage] = []
    private(set) var isGenerating = false
    /// A stop was requested and the streaming task has not unwound yet. The
    /// input bar keeps showing Stop (disabled) until the task finishes.
    private(set) var isStopping = false
    /// True once a download was attempted, so a failure can offer "Continue".
    private(set) var hasStartedDownload = false
    /// Bumped whenever streamed text is published. The conversation view uses
    /// this as the single auto-scroll trigger for streaming updates.
    private(set) var scrollTick = 0

    var draft = ""

    private let historyStore = ChatHistoryStore()
    private var container: ModelContainer?
    private var session: ChatSession?
    private var generationTask: Task<Void, Never>?
    /// Identifies the run that owns `isGenerating` and `generationTask`, so a
    /// late-finishing old task cannot reset state that a newer one already set.
    private var currentRunID: UUID?

    init() {
        messages = historyStore.load().map { stored in
            ChatMessage(
                role: stored.role == "user" ? .user : .assistant,
                text: stored.text,
                reasoning: stored.reasoning
            )
        }
    }

    var isReady: Bool {
        if case .ready = phase { return true }
        return false
    }

    // MARK: - Model lifecycle

    func load() async {
        switch phase {
        case .idle, .failed:
            break
        default:
            return
        }

        phase = .downloading(0)
        hasStartedDownload = true

        #if targetEnvironment(simulator)
            phase = .failed(
                "MLX не работает в симуляторе iOS: ему нужен Metal GPU реального устройства. Запустите приложение на iPhone, iPad или Mac."
            )
            return
        #endif

        // The default buffer pool is sized for a desktop GPU. Phones have far
        // less headroom, so keep the reusable buffer cache small.
        #if os(iOS)
            Memory.cacheLimit = 64 * 1024 * 1024
            // A one-gigabyte download should survive the screen locking.
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false }
        #endif

        do {
            let configuration = ModelConfiguration(
                id: Self.modelID,
                defaultPrompt: "Привет!"
            )

            let container = try await loadModelContainer(
                from: HubDownloader(),
                using: HuggingFaceTokenizerLoader(),
                configuration: configuration,
                progressHandler: { [weak self] progress in
                    let fraction = min(max(progress.fractionCompleted, 0), 1)
                    Task { @MainActor [weak self] in
                        self?.updateDownloadProgress(fraction)
                    }
                }
            )

            self.container = container

            // LFM3 card recommends temperature 0.1, top-k 50 and repetition penalty 1.1.
            let parameters = GenerateParameters(
                // Reasoning and the answer share this budget, so leave room for
                // a long thought plus a full reply.
                maxTokens: 4096,
                maxKVSize: 8192,
                temperature: 0.1,
                topP: 1.0,
                topK: 50,
                repetitionPenalty: 1.1,
                repetitionContextSize: 64
            )

            self.session = ChatSession(
                container,
                instructions: Self.systemPrompt,
                history: Self.chatHistory(from: messages),
                generateParameters: parameters
            )
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func retry() {
        guard case .failed = phase else { return }
        phase = .idle
        Task { await load() }
    }

    func unload() async {
        stop()
        await generationTask?.value
        session = nil
        container = nil
        // MLX keeps a pool of GPU buffers outside Swift's object graph; dropping
        // the session and container is not enough to return that memory.
        Memory.clearCache()
        messages.removeAll()
        phase = .idle
    }

    /// Rebuilds the session context from visible text only. Recorded reasoning
    /// is not replayed: model templates strip old thoughts anyway.
    private static func chatHistory(from messages: [ChatMessage]) -> [Chat.Message] {
        messages.compactMap { message in
            guard !message.text.isEmpty else { return nil }
            return Chat.Message(
                role: message.role == .user ? .user : .assistant,
                content: message.text
            )
        }
    }

    private func persistConversation() {
        historyStore.save(
            messages.compactMap { message in
                guard !message.isStreaming, !message.text.isEmpty else { return nil }
                return StoredChatMessage(
                    role: message.role == .user ? "user" : "assistant",
                    text: message.text,
                    reasoning: message.reasoning
                )
            }
        )
    }

    private func updateDownloadProgress(_ fraction: Double) {
        switch phase {
        case .downloading:
            phase = fraction >= 1 ? .loading : .downloading(fraction)
        default:
            break
        }
    }

    // MARK: - Chat

    func send() {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, isReady, !isGenerating, session != nil else { return }

        draft = ""
        messages.append(ChatMessage(role: .user, text: prompt))
        startGeneration(prompt: prompt)
    }

    /// Re-runs the prompt that produced `id` after the model stopped before
    /// writing an answer. The failed assistant bubble is replaced by a fresh one.
    func retry(_ id: UUID) {
        guard isReady, !isGenerating,
            let index = messages.firstIndex(where: { $0.id == id }),
            !messages[index].isStreaming,
            let userIndex = messages[..<index].lastIndex(where: { $0.role == .user })
        else { return }

        let prompt = messages[userIndex].text
        messages.remove(at: index)
        startGeneration(prompt: prompt)
    }

    private func startGeneration(prompt: String) {
        guard let session else { return }

        let runID = UUID()
        currentRunID = runID
        isStopping = false

        let assistantID = UUID()
        messages.append(
            ChatMessage(id: assistantID, role: .assistant, text: "", isStreaming: true))
        isGenerating = true

        generationTask = Task { [weak self] in
            guard let self else { return }

            var stopReason: GenerateStopReason?
            var tokensPerSecond: Double?
            var wasCancelled = false

            // Coalesce streamed chunks so the observable transcript, and every
            // Markdown view reading it, updates at most every 40 ms.
            let clock = ContinuousClock()
            var pendingReasoning = ""
            var pendingText = ""
            var lastFlush = clock.now

            @MainActor func flush() {
                if !pendingReasoning.isEmpty {
                    self.appendReasoning(pendingReasoning, to: assistantID)
                    pendingReasoning = ""
                }
                if !pendingText.isEmpty {
                    self.append(pendingText, to: assistantID)
                    pendingText = ""
                }
            }

            @MainActor func flushIfNeeded() {
                let now = clock.now
                guard lastFlush.duration(to: now) >= .milliseconds(40) else { return }
                flush()
                lastFlush = now
            }

            do {
                for try await event in session.streamDetails(to: prompt) {
                    if Task.isCancelled {
                        wasCancelled = true
                        break
                    }
                    switch event {
                    case .reasoning(let chunk):
                        pendingReasoning += chunk
                        flushIfNeeded()
                    case .chunk(let chunk):
                        pendingText += chunk
                        flushIfNeeded()
                    case .info(let info):
                        stopReason = info.stopReason
                        tokensPerSecond = info.tokensPerSecond
                    default:
                        break
                    }
                }
            } catch is CancellationError {
                // The user pressed stop; the partial answer stays in the transcript.
                wasCancelled = true
            } catch {
                self.append("\n\n⚠️ \(error.localizedDescription)", to: assistantID)
            }

            if Task.isCancelled { wasCancelled = true }

            // Publish whatever is buffered, including a cancelled or failed turn.
            flush()

            self.finishStreaming(
                runID: runID,
                assistantID: assistantID,
                cancelled: wasCancelled,
                stopReason: stopReason,
                tokensPerSecond: tokensPerSecond
            )
        }
    }

    /// Asks the running task to stop. State is reset by the task itself once it
    /// has unwound, so the UI never offers Send while the stream is still alive.
    func stop() {
        guard generationTask != nil else { return }
        isStopping = true
        generationTask?.cancel()
    }

    func clearConversation() async {
        stop()
        await generationTask?.value
        messages.removeAll()
        historyStore.clear()
        guard let session else { return }
        await session.clear()
    }

    private func append(_ chunk: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text += chunk
        scrollTick += 1
    }

    private func appendReasoning(_ chunk: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].reasoning += chunk
        scrollTick += 1
    }

    private func finishStreaming(
        runID: UUID,
        assistantID: UUID,
        cancelled: Bool,
        stopReason: GenerateStopReason?,
        tokensPerSecond: Double?
    ) {
        // A stale task must not touch state owned by a newer generation.
        guard currentRunID == runID else { return }

        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            messages[index].isStreaming = false
            messages[index].tokensPerSecond = tokensPerSecond
            // A turn that produced no visible text (for example, it was stopped
            // immediately) would otherwise leave an empty bubble behind. A turn
            // that only reasoned still has something to show.
            if messages[index].text.isEmpty, messages[index].reasoning.isEmpty {
                messages.remove(at: index)
            } else if !cancelled, messages[index].text.isEmpty {
                // The stream ended on its own while still thinking: either the
                // max-token budget ran out or the model stopped without answering.
                messages[index].endedWithoutAnswer = true
            }
        }
        persistConversation()

        isGenerating = false
        isStopping = false
        generationTask = nil
        currentRunID = nil
    }

    // MARK: - Debug smoke test

    #if DEBUG
        /// Run the app with `--smoke-test` to verify the model end to end from the CLI.
        func runSmokeTest() async {
            await load()

            guard case .ready = phase, let session else {
                print("SMOKE FAILED: model is not ready: \(phase)")
                exit(1)
            }

            print("SMOKE: model loaded")

            let prompts = [
                "Столица Австралии? Ответь одним предложением.",
                "А сколько примерно людей там живёт? Ответь одним предложением.",
            ]

            for (turn, prompt) in prompts.enumerated() {
                var reasoning = ""
                var answer = ""
                var tokensPerSecond: Double?

                do {
                    for try await event in session.streamDetails(to: prompt) {
                        switch event {
                        case .reasoning(let chunk):
                            reasoning += chunk
                        case .chunk(let chunk):
                            answer += chunk
                        case .info(let info):
                            tokensPerSecond = info.tokensPerSecond
                        default:
                            break
                        }
                    }
                } catch {
                    print("SMOKE FAILED on turn \(turn + 1): \(error)")
                    exit(1)
                }

                let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                print("SMOKE REASONING \(turn + 1): \(reasoning.count) chars")
                print("SMOKE ANSWER \(turn + 1): \(trimmed.count) chars")
                if let tokensPerSecond {
                    print(
                        String(
                            format: "SMOKE SPEED %d: %.1f tok/s", turn + 1,
                            tokensPerSecond))
                }
                print(trimmed)

                guard !trimmed.isEmpty else {
                    print(
                        "SMOKE FAILED on turn \(turn + 1): answer is empty, the model likely ran out of tokens while reasoning"
                    )
                    exit(1)
                }
                guard !trimmed.contains(" thinking"), !trimmed.contains(" response") else {
                    print("SMOKE FAILED on turn \(turn + 1): reasoning tags leaked into the answer")
                    exit(1)
                }
                guard Self.containsCyrillic(trimmed), Self.containsCyrillic(reasoning) else {
                    print("SMOKE FAILED on turn \(turn + 1): expected Russian answer and reasoning")
                    exit(1)
                }
            }

            print("SMOKE OK")
            exit(0)
        }

        private static func containsCyrillic(_ text: String) -> Bool {
            text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        }
    #endif
}

// MARK: - Hugging Face integration

/// Bridges `swift-huggingface` into the downloader protocol used by mlx-swift-lm.
private struct HubDownloader: MLXLMCommon.Downloader {
    private let client: HubClient

    init(client: HubClient = HubClient()) {
        self.client = client
    }

    nonisolated func download(
        id: String,
        revision: String?,
        matching patterns: [String],
        useLatest: Bool,
        progressHandler: @Sendable @escaping (Progress) -> Void
    ) async throws -> URL {
        guard let repoID = Repo.ID(rawValue: id) else {
            throw DownloaderError.invalidRepositoryID(id)
        }

        return try await client.downloadSnapshot(
            of: repoID,
            revision: revision ?? "main",
            matching: patterns,
            progressHandler: { progress in
                progressHandler(progress)
            }
        )
    }
}

private enum DownloaderError: LocalizedError {
    case invalidRepositoryID(String)

    var errorDescription: String? {
        switch self {
        case .invalidRepositoryID(let id):
            "Invalid Hugging Face repository id: \(id)"
        }
    }
}

/// Loads the tokenizer files that ship next to the weights.
private struct HuggingFaceTokenizerLoader: MLXLMCommon.TokenizerLoader {
    nonisolated func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        let upstream = try await AutoTokenizer.from(modelFolder: directory)
        return TokenizerBridge(upstream)
    }
}

/// Adapts a swift-transformers tokenizer to the protocol mlx-swift-lm expects.
private struct TokenizerBridge: MLXLMCommon.Tokenizer {
    private let upstream: any Tokenizers.Tokenizer

    init(_ upstream: any Tokenizers.Tokenizer) {
        self.upstream = upstream
    }

    nonisolated func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    nonisolated func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    nonisolated func convertTokenToId(_ token: String) -> Int? {
        upstream.convertTokenToId(token)
    }

    nonisolated func convertIdToToken(_ id: Int) -> String? {
        upstream.convertIdToToken(id)
    }

    nonisolated var bosToken: String? { upstream.bosToken }
    nonisolated var eosToken: String? { upstream.eosToken }
    nonisolated var unknownToken: String? { upstream.unknownToken }

    nonisolated func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(
                messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}

#if canImport(Darwin)
    import Darwin
#endif
