import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct MemoryFTSV2Tests {
    @Test func mirrorsStayInSyncThroughWritesAndDeletes() async throws {
        let store = try MemoryStore.inMemory()
        let fact = MemoryItem(
            kind: .semantic, text: "Пользователь любит собак породы корги")
        try await store.insert(fact, sources: [])

        let conversationID = UUID()
        let chunk = ConversationChunk(
            conversationID: conversationID,
            messageIDs: ["index-0"],
            text: "User: купил собаку\nAssistant: хорошо",
            userText: "купил собаку",
            assistantText: "хорошо")
        try await store.insertChunk(chunk)

        let initial = try await mirrorIDs(store)
        #expect(initial.memoriesV1 == initial.memoriesV2)
        #expect(initial.chunksV1 == initial.chunksV2)
        #expect(initial.memoriesV2 == [fact.id.uuidString])
        #expect(initial.chunksV2 == [chunk.id.uuidString])

        try await store.delete(id: fact.id)
        try await store.deleteChunks(conversationID: conversationID)
        let afterDelete = try await mirrorIDs(store)
        #expect(afterDelete.memoriesV1.isEmpty)
        #expect(afterDelete.memoriesV2.isEmpty)
        #expect(afterDelete.chunksV1.isEmpty)
        #expect(afterDelete.chunksV2.isEmpty)

        try await store.insert(fact, sources: [])
        try await store.insertChunk(chunk)
        try await store.deleteAll()
        let afterWipe = try await mirrorIDs(store)
        #expect(afterWipe.memoriesV2.isEmpty)
        #expect(afterWipe.chunksV2.isEmpty)
    }

    private func mirrorIDs(
        _ store: MemoryStore
    ) async throws -> (
        memoriesV1: Set<String>, memoriesV2: Set<String>,
        chunksV1: Set<String>, chunksV2: Set<String>
    ) {
        try await store.database.queue.read { db in
            (
                Set(try String.fetchAll(db, sql: "SELECT memory_id FROM memories_fts")),
                Set(try String.fetchAll(db, sql: "SELECT memory_id FROM memories_fts2")),
                Set(try String.fetchAll(db, sql: "SELECT chunk_id FROM chunks_fts")),
                Set(try String.fetchAll(db, sql: "SELECT chunk_id FROM chunks_fts2"))
            )
        }
    }
    @Test func russianInflectionsMatchInTheStemmedIndex() async throws {
        let store = try MemoryStore.inMemory()
        let fact = MemoryItem(kind: .semantic, text: "Пользователь купил собаку")
        try await store.insert(fact, sources: [])

        #expect(try await store.searchFTS("собаки", useFTS2: false).isEmpty)
        #expect(try await store.searchFTS("собаки", useFTS2: true).map(\.memory.id) == [fact.id])
        #expect(try await store.memories(search: "собаки", useFTS2: false).isEmpty)
        #expect(try await store.memories(search: "собаки", useFTS2: true).map(\.id) == [fact.id])
    }

    @Test func rebuildingTheDraftIndexRestoresLegacyRowsWithoutDuplicates() async throws {
        let store = try MemoryStore.inMemory()
        let fact = MemoryItem(kind: .semantic, text: "Постоянный факт")
        let chunk = ConversationChunk(
            conversationID: UUID(), messageIDs: ["index-0"], text: "купил собаку")
        try await store.insert(fact, sources: [])
        try await store.insertChunk(chunk)

        let queue = await store.database.queue
        try await queue.write { db in
            try db.execute(sql: """
                UPDATE meta SET value = '1' WHERE key = 'fts2.rebuilt';
                DELETE FROM memories_fts;
                DELETE FROM chunks_fts;
                """)
        }

        try MemoryMigrations.rebuildFTS2IfNeeded(queue)
        try MemoryMigrations.rebuildFTS2IfNeeded(queue)
        let ids = try await mirrorIDs(store)
        #expect(ids.memoriesV1 == [fact.id.uuidString])
        #expect(ids.memoriesV2 == ids.memoriesV1)
        #expect(ids.chunksV1 == [chunk.id.uuidString])
        #expect(ids.chunksV2 == ids.chunksV1)
        #expect(try await store.searchChunksFTS("собаки", useFTS2: true).count == 1)
    }

    @Test func reciprocalRankFusionCombinesRanks() {
        let first = UUID()
        let second = UUID()
        let third = UUID()
        let scores = MemoryRRF.fuse([[first, second], [third, second]], k: 60)

        #expect(scores[first] == 1.0 / 61)
        #expect(scores[third] == 1.0 / 61)
        #expect(scores[second] == 2.0 / 62)
    }

    @Test func lexicalCoverageUsesInflectionAndIgnoresStopwords() {
        let stems = MemoryTextTokens.informativeStems("Где породы собак?")
        #expect(stems.count == 2)
        #expect(MemoryTextTokens.coverage(of: stems, in: "Купили собаку") == 0.5)
        #expect(MemoryTextTokens.coverage(of: stems, in: "Собак разных пород") == 1)
        #expect(MemoryTextTokens.coverage(of: [], in: "Любой текст") == 0)
    }
}
