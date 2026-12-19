import Foundation

nonisolated enum TextEmbeddingKind: Sendable, Equatable {
    /// A search query.
    case query
    /// A question that expects an answer from the document.
    case question
    /// A document without a title.
    case document
    /// A document with a title or heading path; EmbeddingGemma uses the
    /// `title:` field to place the passage, which helps short passages.
    case titledDocument(String)
}

/// Constants of the embedding recipe. Bump `version` when prefixes, pooling or
/// chunking change, so old vectors stay in their own space.
nonisolated enum TextEmbeddingRecipe {
    static let version = 1
    static let queryPrefix = "task: search result | query: "
    static let questionPrefix = "task: question answering | query: "
    static let documentPrefix = "title: none | text: "
    static let maxBatchSize = 8

    static func input(for text: String, kind: TextEmbeddingKind) -> String {
        switch kind {
        case .query:
            return queryPrefix + text
        case .question:
            return questionPrefix + text
        case .document:
            return documentPrefix + text
        case .titledDocument(let title):
            let cleaned = title
                .replacingOccurrences(of: "|", with: "/")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return "title: \(cleaned.isEmpty ? "none" : cleaned) | text: " + text
        }
    }
}

nonisolated enum RetrievalError: LocalizedError, Equatable {
    case modelUnavailable
    case modelNotDownloaded
    case insufficientMemory
    case invalidEmbedding(String)

    var errorDescription: String? {
        switch self {
        case .modelUnavailable:
            String(localized: "Модель эмбеддингов не загружена.")
        case .modelNotDownloaded:
            String(localized: "Модель эмбеддингов не скачана.")
        case .insufficientMemory:
            String(localized: "Недостаточно свободной памяти для модели эмбеддингов.")
        case .invalidEmbedding(let reason):
            String(localized: "Некорректный вектор: \(reason)")
        }
    }
}
