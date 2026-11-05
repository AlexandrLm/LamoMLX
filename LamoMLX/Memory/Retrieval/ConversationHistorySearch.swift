import Foundation

/// One citable excerpt from another conversation, returned to the model by
/// `query_own_history`.
nonisolated struct ConversationHistorySnippet: Equatable, Sendable {
    let conversationID: UUID
    let title: String
    let date: Date
    let text: String
}

/// Bound by `ChatModel` to the current conversation and memory policy, so the
/// engine never reads the database itself.
typealias ConversationHistorySearch =
    @Sendable (_ query: String) async -> [ConversationHistorySnippet]

/// Deterministic selection for the explicit history tool. It filters the
/// current chat and conversations that no longer exist, ranks keyword hits
/// with the same ranker the background retrieval uses, and caps how much of
/// one chat can crowd out the others.
nonisolated enum ConversationHistorySearchBuilder {
    static let maxSnippetsPerConversation = 2
    static let maxSnippetCharacters = 600

    static func snippets(
        query: String,
        hits: [ChunkSearchHit],
        conversations: [StoredConversation],
        excluding conversationID: UUID? = nil,
        limit: Int = 4
    ) -> [ConversationHistorySnippet] {
        guard limit > 0, !hits.isEmpty, !conversations.isEmpty else { return [] }

        let byID = Dictionary(
            conversations.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        let chunks = hits.map(\.chunk).filter { chunk in
            guard chunk.conversationID != conversationID else { return false }
            return byID[chunk.conversationID] != nil
        }
        guard !chunks.isEmpty else { return [] }

        let allowedIDs = Set(chunks.map(\.id))
        var keywordScores: [UUID: Double] = [:]
        for hit in hits where allowedIDs.contains(hit.chunk.id) {
            keywordScores[hit.chunk.id] = hit.rawBM25
        }

        let ranked = ConversationRanker(
            minimumScore: 0.30,
            mmrLambda: 0.7,
            maxResults: min(8, max(limit * 2, limit))
        ).rank(
            query: query,
            chunks: chunks,
            vectors: [:],
            queryVector: nil,
            keywordScores: keywordScores,
            mode: .keywordOnly)

        var perConversation: [UUID: Int] = [:]
        var result: [ConversationHistorySnippet] = []
        result.reserveCapacity(limit)
        for item in ranked {
            guard result.count < limit else { break }
            let id = item.chunk.conversationID
            guard perConversation[id, default: 0] < maxSnippetsPerConversation,
                let conversation = byID[id]
            else { continue }
            perConversation[id, default: 0] += 1
            result.append(
                ConversationHistorySnippet(
                    conversationID: id,
                    title: conversation.title,
                    date: conversation.updatedAt,
                    text: String(item.chunk.text.prefix(maxSnippetCharacters))))
        }
        return result
    }
}
