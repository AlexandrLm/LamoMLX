import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct MemoryControllerTests {
    private func makeController(
        embeddingModelID: String = MemoryEmbeddingModel.repositoryID
    ) throws -> (MemoryController, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXMemoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let settings = MemorySettings(
            maxActiveMemories: 2_000,
            retentionDays: 180,
            embeddingModelID: embeddingModelID)
        let controller = MemoryController(
            engine: SilentEngine(),
            historyStore: ChatHistoryStore(directory: directory),
            settings: settings)
        return (controller, directory)
    }

    @Test func searchFindsFactsAndPastConversations() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try MemoryStore(directory: directory)
        let fact = MemoryItem(
            kind: .semantic,
            text: "Пользователь обсуждал локальный инференс MLX")
        try await store.insert(
            fact,
            sources: [MemorySource(memoryID: fact.id, quote: fact.text)])

        let chat = UUID()
        try await store.insertChunk(
            ConversationChunk(
                conversationID: chat,
                messageIDs: ["index-0"],
                text: "Пользователь: выбрали MLX для инференса"))

        let results = await controller.search(query: "инференс")
        #expect(results.contains { $0.kind == .fact && $0.text.contains("MLX") })
        #expect(
            results.contains {
                $0.kind == .conversation && $0.conversationID == chat
            })
    }

    /// A checkpoint that exists on disk but is not loaded must not turn the
    /// search into a silent lexical fallback: the diagnostics carry the reason.
    @Test func downloadedCheckpointKeepsSearchLexical() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try MemoryStore(directory: directory)
        let fact = MemoryItem(kind: .semantic, text: "Пользователь выбрал MLX")
        try await store.insert(
            fact,
            sources: [MemorySource(memoryID: fact.id, quote: fact.text)])

        controller.embeddingState = .downloaded
        let results = await controller.search(query: "MLX")
        #expect(!results.isEmpty)

        let diagnostics = try #require(controller.lastSearchDiagnostics)
        #expect(diagnostics.mode == .keywordOnly)
        #expect(diagnostics.keywordReason == .notLoaded)
    }

    @Test func backfillIndexesEveryConversationWithoutSettings() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let history = ChatHistoryStore(directory: directory)
        history.save([
            StoredConversation(
                title: "Первый",
                messages: [
                    StoredChatMessage(role: "user", text: "Обсуждали MLX", reasoning: ""),
                    StoredChatMessage(role: "assistant", text: "Да, выбрали MLX.", reasoning: ""),
                ]),
            StoredConversation(
                title: "Второй",
                messages: [
                    StoredChatMessage(role: "user", text: "Ещё раз про MLX", reasoning: ""),
                    StoredChatMessage(role: "assistant", text: "MLX подходит.", reasoning: ""),
                ]),
        ])

        let inserted = await controller.backfillHistory(force: true)
        #expect(inserted == 2)
        #expect(controller.stats.indexedConversations == 2)

        let results = await controller.search(query: "MLX")
        #expect(results.count == 2)
        #expect(results.allSatisfy { $0.kind == .conversation })
    }

    @Test func naturalLanguageFallbackFindsParaphraseWithoutKeywordOverlap() async throws {
        guard let model = NaturalLanguageEmbedder.model(for: .russian) else { return }
        // A fake Gemma id guarantees the fallback path even on a machine with
        // the real checkpoint cached.
        let (controller, directory) = try makeController(
            embeddingModelID: "test/no-gemma-checkpoint")
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try MemoryStore(directory: directory)
        let texts = [
            "Пользователь предпочитает краткие ответы",
            "Проект использует MLX для локального инференса",
            "Обсуждали локальный инференс на устройстве",
            "Пользователь работает над iOS-приложением",
            "Встреча с командой перенесена на пятницу",
            "Пользователь любит тёмную тему",
            "Сервер развёрнут в европейском регионе",
            "Пользователь любит короткие ответы",
            "Запуск модели без сервера",
            "Пользователь работает над приложением для iPhone",
        ]
        let targetText = "Пользователь любит короткие ответы"
        var targetID: UUID?
        for text in texts {
            let item = MemoryItem(kind: .semantic, text: text)
            if text == targetText { targetID = item.id }
            try await store.insert(item, sources: [])
        }
        guard let targetID else { return }

        controller.handleEngineReady()
        var space: MemoryEmbeddingSpace?
        for _ in 0..<200 {
            space = try? await store.activeSpace(
                for: .naturalLanguage,
                modelID: model.id,
                dim: model.dimension,
                version: NaturalLanguageEmbedder.spaceVersion)
            if let space, space.readyCount >= texts.count { break }
            try? await Task.sleep(for: .milliseconds(25))
        }
        #expect(space?.readyCount == texts.count)
        #expect(try await store.searchFTS("Пиши покороче").isEmpty)
        #expect(try await store.searchChunksFTS("Пиши покороче").isEmpty)

        let results = await controller.search(query: "Пиши покороче", limit: 5)
        #expect(results.contains { $0.id == targetID && $0.kind == .fact })
    }

    @Test func searchRecordsKeywordDiagnosticsAndHealth() async throws {
        let (controller, directory) = try makeController(
            embeddingModelID: "test/no-gemma-checkpoint")
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try MemoryStore(directory: directory)
        try await store.insert(
            MemoryItem(kind: .semantic, text: "Проект использует MLX"),
            sources: [])

        let results = await controller.search(query: "MLX")
        #expect(!results.isEmpty)
        #expect(controller.lastSearchDiagnostics?.mode == .keywordOnly)
        #expect(controller.lastSearchDiagnostics?.query == "MLX")

        let health = await controller.health()
        #expect(health.storeAvailable)
        #expect(health.lastSearch?.query == "MLX")
        #expect(health.pendingJobs == controller.stats.pendingJobs)
    }

    @Test func clearAllRemovesFactsChunksAndJobs() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try MemoryStore(directory: directory)
        let fact = MemoryItem(kind: .semantic, text: "Факт для очистки")
        try await store.insert(
            fact, sources: [MemorySource(memoryID: fact.id, quote: fact.text)])
        try await store.insertChunk(
            ConversationChunk(
                conversationID: UUID(),
                messageIDs: ["index-0"],
                text: "Пользователь: фрагмент"))
        _ = try await store.enqueue(
            MemoryJob(kind: .embeddingBuild, payload: "{}"))

        await controller.clearAll()
        #expect(controller.stats.total == 0)
        #expect(controller.stats.chunks == 0)
        #expect(controller.stats.pendingJobs == 0)
    }

    @Test func markReviewedClearsTheFlagWithoutTouchingTheText() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try MemoryStore(directory: directory)
        let item = MemoryItem(
            kind: .semantic,
            text: "Спорный, но полезный факт",
            needsReview: true)
        try await store.insert(item, sources: [])

        await controller.markReviewed(id: item.id)

        let updated = try await store.memory(id: item.id)
        #expect(updated?.needsReview == false)
        #expect(updated?.text == item.text)
    }

    @Test func indexingAfterChatDeletionDoesNotResurrectChunks() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let conversationID = UUID()
        await controller.removeConversationChunks(conversationID: conversationID)
        controller.indexTurn(
            conversationID: conversationID,
            messages: [
                ChatMessage(role: .user, text: "Вопрос"),
                ChatMessage(role: .assistant, text: "Ответ"),
            ])

        for _ in 0..<20 {
            await controller.refreshStats()
            if controller.stats.chunks == 0 { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.stats.chunks == 0)
    }

    @Test func lowMemoryStateRecoversWhenSceneBecomesActive() throws {
        let (controller, directory) = try makeController(
            embeddingModelID: "test/no-gemma-checkpoint")
        defer { try? FileManager.default.removeItem(at: directory) }

        controller.embeddingState = .lowMemory
        controller.handleSceneActive()

        #expect(controller.embeddingState == .notDownloaded)
    }

    @Test func extractionInputReadsTextWithoutDecodingImages() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXMemoryExtractInput-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let firstID = UUID()
        let secondID = UUID()
        let conversation = StoredConversation(
            title: "Фото",
            messages: [
                StoredChatMessage(
                    role: "user",
                    text: "Мой любимый язык — Swift",
                    reasoning: "",
                    id: firstID,
                    attachments: [.image(ChatImage(data: Data([0xFF, 0xD8, 0xFF])))]),
                StoredChatMessage(
                    role: "assistant",
                    text: "Отлично!",
                    reasoning: "",
                    id: secondID),
            ])
        store.save([conversation])

        let messages = MemoryController.extractionInput(
            store: store,
            conversationID: conversation.id,
            messageIDs: [firstID, secondID])
        #expect(messages?.map(\.text) == ["Мой любимый язык — Swift", "Отлично!"])
    }
}

struct MemorySearchRankingTests {
    @Test func weakSemanticSimilarityIsNoise() {
        #expect(MemorySearchRanking.score(semantic: 0.1, keyword: nil) == 0)
        #expect(MemorySearchRanking.score(semantic: 0.29, keyword: nil) == 0)
        #expect(MemorySearchRanking.score(semantic: 0.31, keyword: nil) > 0)
    }

    @Test func keywordHitSurvivesWeakSemanticSimilarity() {
        #expect(MemorySearchRanking.score(semantic: -1, keyword: -2) > 0)
    }

    @Test func diversifyDropsDuplicatesAndCapsOneConversation() {
        let chat = UUID()
        let results = [
            MemorySearchResult(
                id: UUID(), kind: .fact, text: "Краткие ответы",
                createdAt: .now, conversationID: nil, score: 0.9),
            MemorySearchResult(
                id: UUID(), kind: .fact, text: "Краткие ответы!",
                createdAt: .now, conversationID: nil, score: 0.8),
            MemorySearchResult(
                id: UUID(), kind: .conversation, text: "Первый фрагмент",
                createdAt: .now, conversationID: chat, score: 0.7),
            MemorySearchResult(
                id: UUID(), kind: .conversation, text: "Второй фрагмент",
                createdAt: .now, conversationID: chat, score: 0.6),
            MemorySearchResult(
                id: UUID(), kind: .conversation, text: "Третий фрагмент",
                createdAt: .now, conversationID: chat, score: 0.5),
        ]

        let selected = MemorySearchRanking.diversify(
            results, limit: 10, perConversation: 2)
        #expect(selected.count == 3)
        #expect(selected.filter { $0.kind == .conversation }.count == 2)
    }

    @Test func importanceAndFreshnessAdjustRelevanceWithoutOverridingIt() {
        let relevant = MemorySearchRanking.adjust(
            0.60, importance: 0.9, ageDays: 0, halfLife: 180)
        let marginal = MemorySearchRanking.adjust(
            0.10, importance: 1, ageDays: 0, halfLife: 180)
        #expect(relevant > marginal)

        let oldImportant = MemorySearchRanking.adjust(
            0.50, importance: 1, ageDays: 365, halfLife: 30)
        let freshUnimportant = MemorySearchRanking.adjust(
            0.50, importance: 0, ageDays: 0, halfLife: 30)
        #expect(oldImportant > freshUnimportant)
    }

    @Test func factContainedInAConversationChunkIsNotReturnedTwice() {
        let factText = "Пользователь предпочитает краткие ответы"
        let chat = UUID()
        let results = [
            MemorySearchResult(
                id: UUID(), kind: .fact, text: factText,
                createdAt: .now, conversationID: nil, score: 0.9),
            MemorySearchResult(
                id: UUID(), kind: .conversation,
                text: "User: \(factText)\nAssistant: Понял",
                createdAt: .now, conversationID: chat, score: 0.8),
        ]

        let selected = MemorySearchRanking.diversify(
            results, limit: 10, perConversation: 2)
        #expect(selected.count == 1)
    }
}

/// The controller must work without MLX in unit tests; extraction is not
/// exercised here, so completions return an empty string.
final class SilentEngine: InferenceEngineProtocol {
    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        progress(1)
    }

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in continuation.finish() }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }

    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
