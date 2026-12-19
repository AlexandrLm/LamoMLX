import Foundation
import HuggingFace
import MLXLMCommon
import Tokenizers

/// Bridges `swift-huggingface` into the downloader protocol used by mlx-swift-lm.
struct HubDownloader: MLXLMCommon.Downloader {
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
