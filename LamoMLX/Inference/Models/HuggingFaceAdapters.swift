import Foundation
import HuggingFace
import MLXLMCommon
import Tokenizers

/// Bridges `ModelDownloader` into the downloader protocol of mlx-swift-lm.
struct HubDownloader: MLXLMCommon.Downloader {
    nonisolated func download(
        id: String,
        revision: String?,
        matching patterns: [String],
        useLatest: Bool,
        progressHandler: @Sendable @escaping (Progress) -> Void
    ) async throws -> URL {
        try await ModelDownloader.shared.snapshot(
            of: id, revision: revision ?? "main", matching: patterns
        ) { received, total in
            let progress = Progress(totalUnitCount: total)
            progress.completedUnitCount = received
            progressHandler(progress)
        }
    }
}

/// Downloads like `HubDownloader`, then holds the caller until the app is in
/// the foreground: what follows a download is loading weights onto the GPU.
struct ForegroundDownloader: MLXLMCommon.Downloader {
    private let base = HubDownloader()

    nonisolated func download(
        id: String,
        revision: String?,
        matching patterns: [String],
        useLatest: Bool,
        progressHandler: @Sendable @escaping (Progress) -> Void
    ) async throws -> URL {
        let directory = try await base.download(
            id: id, revision: revision, matching: patterns, useLatest: useLatest,
            progressHandler: progressHandler)
        await GPUWorkGate.shared.waitUntilResumed()
        try Task.checkCancellation()
        return directory
    }
}

enum DownloaderError: LocalizedError {
    case invalidRepositoryID(String)

    var errorDescription: String? {
        switch self {
        case .invalidRepositoryID(let id):
            String(
                localized: "Некорректный идентификатор репозитория Hugging Face: \(id)")
        }
    }
}

/// Loads the tokenizer files that ship next to the weights.
struct HuggingFaceTokenizerLoader: MLXLMCommon.TokenizerLoader {
    nonisolated func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        let upstream = try await AutoTokenizer.from(modelFolder: directory)
        return TokenizerBridge(upstream)
    }
}

/// Adapts a swift-transformers tokenizer to the protocol mlx-swift-lm expects.
struct TokenizerBridge: MLXLMCommon.Tokenizer {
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
