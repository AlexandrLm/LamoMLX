import Foundation
import Testing

@testable import LamoMLX

struct MemoryStoreTests {
    @Test func insertsReadsAndDeletesWithProvenance() async throws {
        let store = try MemoryStore.inMemory()
        let item = MemoryItem(
            kind: .semantic,
            text: "Пользователь предпочитает краткие ответы",
            importance: 0.8,
            confidence: 0.9)
        let conversationID = UUID()
        let source = MemorySource(
            memoryID: item.id,
            conversationID: conversationID,
            messageID: UUID(),
            quote: "краткие ответы")

        try await store.insert(item, sources: [source])

        #expect(try await store.activeCount() == 1)
        #expect(try await store.memory(id: item.id)?.text == item.text)
        let sources = try await store.sources(for: item.id)
        #expect(sources.count == 1)
        #expect(sources.first?.conversationID == conversationID)

        let stats = try await store.stats()
        #expect(stats.total == 1)
        #expect(stats.semantic == 1)
        #expect(stats.active == 1)

        #expect(try await store.delete(id: item.id) == 1)
        #expect(try await store.activeCount() == 0)
        #expect(try await store.sources(for: item.id).isEmpty)
    }

    @Test func ftsTracksInsertUpdateAndDelete() async throws {
        let store = try MemoryStore.inMemory()
        var item = MemoryItem(
            kind: .episodic,
            text: "Обсуждали переход проекта на локальный инференс",
            importance: 0.7)
        try await store.insert(item, sources: [])

        #expect(try await store.searchFTS("локальный").count == 1)
        #expect(try await store.searchFTS("инференс").count == 1)

        item.text = "Обсуждали переход проекта на MLX"
        item.normalizedText = MemoryTextNormalizer.normalize(item.text)
        item.updatedAt = Date()
        try await store.update(item)

        #expect(try await store.searchFTS("локальный").isEmpty)
        #expect(try await store.searchFTS("MLX").count == 1)

        try await store.delete(id: item.id)
        #expect(try await store.searchFTS("MLX").isEmpty)
    }

    @Test func removingChatKeepsCorroboratedMemories() async throws {
        let store = try MemoryStore.inMemory()
        let firstChat = UUID()
        let secondChat = UUID()
        let exclusive = MemoryItem(kind: .semantic, text: "Факт только из первого чата")
        let shared = MemoryItem(kind: .semantic, text: "Факт из двух чатов")

        try await store.insert(
            exclusive,
            sources: [
                MemorySource(
                    memoryID: exclusive.id, conversationID: firstChat, quote: "первый")
            ])
        try await store.insert(
            shared,
            sources: [
                MemorySource(
                    memoryID: shared.id, conversationID: firstChat, quote: "первый"),
                MemorySource(
                    memoryID: shared.id, conversationID: secondChat, quote: "второй"),
            ])

        let deleted = try await store.removeSources(conversationID: firstChat)

        #expect(deleted == 1)
        #expect(try await store.activeCount() == 1)
        #expect(try await store.memory(id: exclusive.id) == nil)
        #expect(try await store.memory(id: shared.id) != nil)
        #expect(try await store.sources(for: shared.id).count == 1)
    }

    @Test func identicalQuoteFromAnotherChatKeepsCorroboration() async throws {
        let store = try MemoryStore.inMemory()
        let firstChat = UUID()
        let secondChat = UUID()
        let item = MemoryItem(kind: .semantic, text: "Пользователь любит чай")

        try await store.insert(
            item,
            sources: [
                MemorySource(
                    memoryID: item.id, conversationID: firstChat, quote: "люблю чай")
            ])
        try await store.addSource(
            MemorySource(
                memoryID: item.id, conversationID: secondChat, quote: "люблю чай"))

        #expect(try await store.sources(for: item.id).count == 2)
        #expect(try await store.removeSources(conversationID: firstChat) == 0)
        #expect(try await store.memory(id: item.id) != nil)
    }

    @Test func exactAndStructuredLookupsFindActiveOnly() async throws {
        let store = try MemoryStore.inMemory()
        let item = MemoryItem(
            kind: .semantic,
            text: "Пользователь работает над LAM",
            subject: "пользователь",
            predicate: "работает над",
            object: "LAM")
        try await store.insert(item, sources: [])

        #expect(
            try await store.memory(normalizedText: item.normalizedText)?.id == item.id)
        #expect(
            try await store.memory(
                structuredKey: item.structuredKey!, excluding: UUID())?.id == item.id)

        try await store.setStatus(.archived, id: item.id)
        let active = try await store.activeMemories()
        #expect(active.isEmpty)
        #expect(try await store.memory(normalizedText: item.normalizedText) == nil)
    }

    @Test func consolidationArchivesExpiredAndStaleMemories() async throws {
        let store = try MemoryStore.inMemory()
        let expired = MemoryItem(
            kind: .semantic, text: "Истёкший факт",
            expiresAt: Date().addingTimeInterval(-60))
        let oldEvent = MemoryItem(
            kind: .episodic, text: "Старое событие", importance: 0.4,
            createdAt: Date().addingTimeInterval(-400 * 86_400),
            updatedAt: Date().addingTimeInterval(-400 * 86_400))
        let staleFact = MemoryItem(
            kind: .semantic, text: "Забытый факт", importance: 0.2,
            updatedAt: Date().addingTimeInterval(-500 * 86_400))
        let kept = MemoryItem(
            kind: .semantic, text: "Важный факт", importance: 0.9,
            updatedAt: Date().addingTimeInterval(-500 * 86_400))
        for item in [expired, oldEvent, staleFact, kept] {
            try await store.insert(item, sources: [])
        }

        try await store.archiveExpired()
        try await store.archiveEpisodic(
            olderThan: Date().addingTimeInterval(-180 * 86_400))
        try await store.archiveStaleSemantic(
            olderThan: Date().addingTimeInterval(-365 * 86_400))

        #expect(try await store.memory(id: expired.id)?.status == .archived)
        #expect(try await store.memory(id: oldEvent.id)?.status == .archived)
        #expect(try await store.memory(id: staleFact.id)?.status == .archived)
        #expect(try await store.memory(id: kept.id)?.status == .active)
    }

    @Test func provenanceIsPrunedPerMemory() async throws {
        let store = try MemoryStore.inMemory()
        let item = MemoryItem(kind: .semantic, text: "Факт с источниками")
        let sources = (0..<8).map { index in
            MemorySource(
                memoryID: item.id,
                quote: "цитата \(index)",
                createdAt: Date(timeIntervalSince1970: Double(index)))
        }
        try await store.insert(item, sources: sources)
        try await store.pruneSources(perMemory: 5)

        #expect(try await store.sources(for: item.id).count == 5)
    }

    @Test func expiredMemoriesAreNotActive() async throws {
        let store = try MemoryStore.inMemory()
        let item = MemoryItem(
            kind: .semantic,
            text: "Временный факт",
            expiresAt: Date().addingTimeInterval(-60))
        try await store.insert(item, sources: [])

        #expect(try await store.activeCount() == 0)
        #expect(try await store.activeMemories().isEmpty)
        #expect(try await store.searchFTS("временный").isEmpty)
        #expect(try await store.memories(status: .active).isEmpty)
        #expect(try await store.stats().active == 0)
    }

    @Test func listFiltersByKindReviewAndPin() async throws {
        let store = try MemoryStore.inMemory()
        let semantic = MemoryItem(
            kind: .semantic, text: "Краткие ответы", needsReview: true)
        let episodic = MemoryItem(kind: .episodic, text: "Выбрали MLX")
        try await store.insert(semantic, sources: [])
        try await store.insert(episodic, sources: [])
        try await store.setPinned(true, id: episodic.id)

        #expect(try await store.memories(kind: .semantic).count == 1)
        #expect(try await store.memories(needsReview: true).first?.id == semantic.id)
        #expect(try await store.memories(pinned: true).first?.id == episodic.id)
        #expect(try await store.memories(search: "MLX").count == 1)
    }
}

struct MemoryFTSTests {
    @Test func quotesAndOperatorsCannotEscapeTheQuery() {
        let query = MemoryFTS.matchQuery(for: #"NEAR("секрет" OR * -) :"#)
        #expect(query.contains("\"NEAR\"*") == false)
        #expect(query.contains("\"секрет\"*"))
        #expect(query.contains(" OR "))
    }

    @Test func emptyAndTinyQueriesAreRejected() {
        #expect(MemoryFTS.matchQuery(for: " ").isEmpty)
        #expect(MemoryFTS.matchQuery(for: "a").isEmpty)
    }

    @Test func stopwordsAreDroppedAndShortTokensHaveNoPrefix() {
        #expect(MemoryFTS.matchQuery(for: "как дела").isEmpty)

        let query = MemoryFTS.matchQuery(for: "на собаку юг")
        #expect(!query.contains("\"на\""))
        #expect(query.contains("\"собаку\"*"))
        #expect(query.contains("\"юг\""))
        #expect(!query.contains("\"юг\"*"))
        #expect(MemoryFTS.matchQuery(for: "собаки породы") == "\"собаки\"* OR \"породы\"*")
    }

    @Test func strictPassRequiresAllRareWords() {
        let passes = MemoryFTS.matchQueries(for: "проект квантизация lamomlx")
        #expect(
            passes.strict
                == "\"квантизация\"* AND \"lamomlx\"* AND \"проект\"*")
        #expect(passes.relaxed.contains(" OR "))
        #expect(passes.relaxed != passes.strict)
        #expect(MemoryFTS.matchQueries(for: "собаки породы").strict.contains(" AND "))
    }

    @Test func strictPassRanksTheTwoRareWordsDocumentFirst() async throws {
        let store = try MemoryStore.inMemory()
        let both = MemoryItem(
            kind: .semantic, text: "Проект LamoMLX использует квантизацию")
        let one = MemoryItem(kind: .semantic, text: "Проект использует таблицы")
        try await store.insert(both, sources: [])
        try await store.insert(one, sources: [])

        let hits = try await store.searchFTS("проект квантизация lamomlx")
        #expect(hits.first?.memory.id == both.id)
        #expect(hits.contains { $0.memory.id == one.id })
    }

    @Test func listSearchWithoutValidTokensReturnsNoRows() async throws {
        let store = try MemoryStore.inMemory()
        try await store.insert(
            MemoryItem(kind: .semantic, text: "Обычный факт"), sources: [])
        #expect(try await store.memories(search: "a").isEmpty)
    }

    @Test func russianPrefixesMatchInflectedWords() async throws {
        let store = try MemoryStore.inMemory()
        try await store.insert(
            MemoryItem(kind: .semantic, text: "Пользователь предпочитает короткие ответы"),
            sources: [])
        try await store.insert(
            MemoryItem(kind: .episodic, text: "Обсуждали локальный инференс"),
            sources: [])

        #expect(try await store.searchFTS("коротк").count == 1)
        #expect(try await store.searchFTS("инференс").count == 1)
        #expect(try await store.searchFTS("совершенно другое").isEmpty)
    }
}

struct MemoryEmbeddingSpaceTests {
    private func vector(_ values: [Float]) -> [Float] {
        MemoryVectorCodec.normalized(values)!
    }

    @Test func activationRequiresEveryActiveMemory() async throws {
        let store = try MemoryStore.inMemory()
        let first = MemoryItem(kind: .semantic, text: "Первый факт")
        let second = MemoryItem(kind: .semantic, text: "Второй факт")
        try await store.insert(first, sources: [])
        try await store.insert(second, sources: [])

        let space = try await store.beginSpace(
            provider: .embeddingGemma, modelID: "test", dim: 4)
        try await store.storeEmbedding(
            memoryID: first.id, space: space, vector: vector([1, 0, 0, 0]))

        await #expect(throws: MemoryError.self) {
            try await store.activateSpace(space)
        }
        #expect(try await store.activeSpace(for: .embeddingGemma) == nil)

        try await store.storeEmbedding(
            memoryID: second.id, space: space, vector: vector([0, 1, 0, 0]))
        #expect(try await store.activateSpace(space) == true)
        #expect(try await store.activeSpace(for: .embeddingGemma)?.status == .active)
    }

    @Test func vectorsFromDifferentSpacesAreNeverReturned() async throws {
        let store = try MemoryStore.inMemory()
        let item = MemoryItem(kind: .semantic, text: "Факт")
        try await store.insert(item, sources: [])

        let first = try await store.beginSpace(
            provider: .embeddingGemma, modelID: "model-a", dim: 4)
        try await store.storeEmbedding(
            memoryID: item.id, space: first, vector: vector([1, 0, 0, 0]))
        try await store.activateSpace(first)

        let second = try await store.beginSpace(
            provider: .embeddingGemma, modelID: "model-b", dim: 4)
        try await store.storeEmbedding(
            memoryID: item.id, space: second, vector: vector([0, 1, 0, 0]))

        let firstVectors = try await store.activeEmbeddings(space: first)
        let secondVectors = try await store.activeEmbeddings(space: second)
        #expect(firstVectors[item.id] == vector([1, 0, 0, 0]))
        #expect(secondVectors[item.id] == vector([0, 1, 0, 0]))
    }

    @Test func vectorCodecRejectsWrongLengthAndNaN() {
        let data = MemoryVectorCodec.encode([1, 2, 3])
        #expect(MemoryVectorCodec.decode(data, dim: 3) == [1, 2, 3])
        #expect(MemoryVectorCodec.decode(data, dim: 4) == nil)
        #expect(MemoryVectorCodec.normalized([.nan, 0]) == nil)
        #expect(MemoryVectorCodec.normalized([0, 0]) == nil)
    }

    @Test func vectorCodecPreservesLittleEndianLayout() {
        let bytes = Data([
            0x00, 0x00, 0x80, 0x3f,
            0x00, 0x00, 0x00, 0x80,
            0x45, 0x23, 0xc1, 0x7f,
        ])
        let bits: [UInt32] = [0x3f800000, 0x80000000, 0x7fc12345]
        let vector = bits.map(Float.init(bitPattern:))
        #expect(MemoryVectorCodec.encode(vector) == bytes)

        let slice = (Data([0xff]) + bytes).dropFirst()
        #expect(MemoryVectorCodec.decode(slice, dim: bits.count)?.map(\.bitPattern) == bits)
        #expect(MemoryVectorCodec.decode(slice.dropLast(), dim: bits.count) == nil)
        #expect(MemoryVectorCodec.decode(bytes, dim: Int.max) == nil)
    }

    @Test func activeChunkEmbeddingsFollowsNewestOrder() async throws {
        let store = try MemoryStore.inMemory()
        let space = try await store.beginSpace(
            provider: .embeddingGemma, modelID: "test", dim: 2)
        let conversationID = UUID()
        let oldest = ConversationChunk(
            conversationID: conversationID, messageIDs: ["index-0"],
            text: "User: Первый", createdAt: Date(timeIntervalSince1970: 10))
        let middle = ConversationChunk(
            conversationID: conversationID, messageIDs: ["index-2"],
            text: "User: Второй", createdAt: Date(timeIntervalSince1970: 20))
        let newest = ConversationChunk(
            conversationID: conversationID, messageIDs: ["index-4"],
            text: "User: Третий", createdAt: Date(timeIntervalSince1970: 30))

        for chunk in [oldest, middle, newest] {
            try await store.insertChunk(chunk)
            try await store.storeChunkEmbedding(
                chunkID: chunk.id, space: space, vector: vector([1, 0]))
        }

        let capped = try await store.activeChunkEmbeddings(space: space, limit: 2)
        #expect(Set(capped.keys) == Set([middle.id, newest.id]))
    }
}

struct MemoryJobTests {
    @Test func enqueueDeduplicatesAndTracksRetries() async throws {
        let store = try MemoryStore.inMemory()
        let job = MemoryJob(kind: .extraction, payload: #"{"messageIDs":[]}"#)

        #expect(try await store.enqueue(job) == true)
        #expect(try await store.enqueue(job) == false)
        #expect(try await store.pendingJobCount() == 1)

        let running = try await store.nextJob()
        #expect(running?.id == job.id)
        #expect(running?.status == .running)

        try await store.failJob(job.id, retryDelay: 0)
        let retried = try await store.nextJob()
        #expect(retried?.id == job.id)

        try await store.failJob(job.id, retryDelay: 0)
        #expect(try await store.failedJobCount() == 1)
        #expect(try await store.stats().failedJobs == 1)
        #expect(try await store.nextJob() == nil)
    }

    @Test func runningJobsAreRecoveredAfterCrash() async throws {
        let store = try MemoryStore.inMemory()
        let job = MemoryJob(kind: .extraction, payload: "payload")
        try await store.enqueue(job)
        _ = try await store.nextJob()

        try await store.resetRunningJobs()
        let recovered = try await store.nextJob()
        #expect(recovered?.id == job.id)
    }

    @Test func requeueDoesNotConsumeAnAttempt() async throws {
        let store = try MemoryStore.inMemory()
        let job = MemoryJob(kind: .extraction, payload: "payload")
        try await store.enqueue(job)
        let running = try await store.nextJob()!
        try await store.requeueJob(running.id)
        let again = try await store.nextJob()
        #expect(again?.attempts == 0)
    }
}
