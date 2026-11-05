import Foundation
import Testing

@testable import LamoMLX

struct ConversationHistorySearchTests {
    @Test func currentConversationIsExcluded() {
        let current = UUID()
        let other = UUID()
        let now = Date()
        let snippets = ConversationHistorySearchBuilder.snippets(
            query: "mlx",
            hits: [
                hit(conversationID: current, text: "текущий чат", date: now),
                hit(conversationID: other, text: "прошлый чат", date: now),
            ],
            conversations: [
                conversation(id: current, title: "Текущий", date: now),
                conversation(id: other, title: "Прошлый", date: now),
            ],
            excluding: current,
            limit: 4
        )
        #expect(snippets.count == 1)
        #expect(snippets.first?.title == "Прошлый")
        #expect(snippets.first?.text == "прошлый чат")
        #expect(snippets.first?.conversationID == other)
    }

    @Test func conversationsMissingFromHistoryAreSkipped() {
        let orphan = UUID()
        let snippets = ConversationHistorySearchBuilder.snippets(
            query: "mlx",
            hits: [hit(conversationID: orphan, text: "осиротевший чат")],
            conversations: [],
            limit: 4
        )
        #expect(snippets.isEmpty)
    }

    @Test func oneConversationCannotFillEverySlot() {
        let id = UUID()
        let now = Date()
        let hits = (1...5).map {
            hit(conversationID: id, text: "фрагмент \($0)", date: now)
        }
        let snippets = ConversationHistorySearchBuilder.snippets(
            query: "фрагмент",
            hits: hits,
            conversations: [conversation(id: id, title: "Один чат", date: now)],
            limit: 4
        )
        #expect(snippets.count == 2)
        #expect(snippets.allSatisfy { $0.conversationID == id })
    }

    @Test func overallLimitAndMetadataAreKept() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let ids = (1...3).map { _ in UUID() }
        let hits = ids.map { hit(conversationID: $0, text: "текст", date: now) }
        let conversations = ids.enumerated().map { index, id in
            conversation(id: id, title: "Чат \(index)", date: now)
        }
        let snippets = ConversationHistorySearchBuilder.snippets(
            query: "текст",
            hits: hits,
            conversations: conversations,
            limit: 2
        )
        #expect(snippets.count == 2)
        #expect(snippets.allSatisfy { $0.date == now })
        #expect(snippets.allSatisfy { !$0.title.isEmpty })
    }

    // MARK: - Helpers

    private func hit(
        conversationID: UUID,
        text: String,
        date: Date = Date()
    ) -> ChunkSearchHit {
        ChunkSearchHit(
            chunk: ConversationChunk(
                conversationID: conversationID,
                messageIDs: ["index-0"],
                text: text,
                createdAt: date),
            rawBM25: -6)
    }

    private func conversation(
        id: UUID,
        title: String,
        date: Date
    ) -> StoredConversation {
        StoredConversation(
            id: id,
            title: title,
            createdAt: date,
            updatedAt: date)
    }
}
