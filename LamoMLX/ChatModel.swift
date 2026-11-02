import Foundation
import HuggingFace
import MLX
import MLXLLM
import MLXLMCommon
import Observation
import Tokenizers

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

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        reasoning: String = "",
        isStreaming: Bool = false
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.isStreaming = isStreaming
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
    static let modelTitle = "LFM3 1.7B · 4-bit MLX"
    static let approximateSize = "≈ 1 ГБ"

    private(set) var phase: Phase = .idle
    private(set) var messages: [ChatMessage] = []
    private(set) var isGenerating = false

    var draft = ""

    private var container: ModelContainer?
    private var session: ChatSession?
    private var generationTask: Task<Void, Never>?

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
                maxTokens: 2048,
                maxKVSize: 8192,
                temperature: 0.1,
                topP: 1.0,
                topK: 50,
                repetitionPenalty: 1.1,
                repetitionContextSize: 64
            )

            self.session = ChatSession(
                container,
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

    func unload() {
        stop()
        session = nil
        container = nil
        messages.removeAll()
        phase = .idle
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
        guard !prompt.isEmpty, isReady, !isGenerating, let session else { return }

        draft = ""
        messages.append(ChatMessage(role: .user, text: prompt))

        let assistantID = UUID()
        messages.append(
            ChatMessage(id: assistantID, role: .assistant, text: "", isStreaming: true))
        isGenerating = true

        generationTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await event in session.streamDetails(to: prompt) {
                    if Task.isCancelled { break }
                    switch event {
                    case .reasoning(let chunk):
                        self.appendReasoning(chunk, to: assistantID)
                    case .chunk(let chunk):
                        self.append(chunk, to: assistantID)
                    default:
                        break
                    }
                }
            } catch is CancellationError {
                // The user pressed stop; the partial answer stays in the transcript.
            } catch {
                self.append("\n\n⚠️ \(error.localizedDescription)", to: assistantID)
            }
            self.finishStreaming(assistantID)
        }
    }

    func stop() {
        generationTask?.cancel()
        generationTask = nil
        if let index = messages.lastIndex(where: { $0.isStreaming }) {
            messages[index].isStreaming = false
        }
        isGenerating = false
    }

    func clearConversation() {
        guard !isGenerating else { return }
        messages.removeAll()
        guard let session else { return }
        Task { await session.clear() }
    }

    private func append(_ chunk: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text += chunk
    }

    private func appendReasoning(_ chunk: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].reasoning += chunk
    }

    private func finishStreaming(_ id: UUID) {
        if let index = messages.firstIndex(where: { $0.id == id }) {
            messages[index].isStreaming = false
            // A turn that produced no visible text (for example, it was stopped
            // immediately) would otherwise leave an empty bubble behind. A turn
            // that only reasoned still has something to show.
            if messages[index].text.isEmpty, messages[index].reasoning.isEmpty {
                messages.remove(at: index)
            }
        }
        isGenerating = false
        generationTask = nil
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
                "What is the capital of Australia? Answer in one short sentence.",
                "And roughly how many people live there? Answer in one short sentence.",
            ]

            for (turn, prompt) in prompts.enumerated() {
                var answer = ""
                do {
                    for try await chunk in session.streamResponse(to: prompt) {
                        answer += chunk
                    }
                } catch {
                    print("SMOKE FAILED on turn \(turn + 1): \(error)")
                    exit(1)
                }

                print("SMOKE ANSWER \(turn + 1):\n\(answer)")
            }

            print("SMOKE OK")
            exit(0)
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
