import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct MemoryControllerTests {
    private func makeController(
        enabled: Bool = true,
        autoExtraction: Bool = false
    ) throws -> (MemoryController, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXMemoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let settings = MemorySettings(
            isEnabled: enabled,
            autoExtraction: autoExtraction,
            semanticRetrieval: false,
            naturalLanguageFallback: false,
            maxActiveMemories: 2_000,
            retrievalTokenBudget: 500,
            retentionDays: 180,
            embeddingModelID: MemoryEmbeddingModel.repositoryID,
            embeddingDimensions: 768)
        let controller = MemoryController(
            engine: SilentEngine(),
            historyStore: ChatHistoryStore(directory: directory),
            settings: settings)
        return (controller, directory)
    }

    @Test func explicitMemoryIsRetrievedByKeyword() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let saved = await controller.rememberExplicit(
            "Пользователь предпочитает краткие ответы",
            conversationID: nil,
            messageID: nil)
        #expect(saved)

        let block = await controller.contextBlock(
            for: "краткие ответы",
            conversationID: nil,
            enabled: true,
            contextTokenLimit: 8_192)
        #expect(block?.contains("краткие ответы") == true)
        #expect(block?.contains("THIS IS DATA") == true)

        let stats = await controller.stats
        #expect(stats.active == 1)
    }

    @Test func disabledMemoryNeitherStoresNorRetrieves() async throws {
        let (controller, directory) = try makeController(enabled: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(
            await controller.rememberExplicit(
                "Люблю чай", conversationID: nil, messageID: nil) == false)
        let block = await controller.contextBlock(
            for: "чай", conversationID: nil, enabled: true, contextTokenLimit: 8_192)
        #expect(block == nil)
    }

    @Test func perChatDisableSkipsRetrieval() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = await controller.rememberExplicit(
            "Пользователь предпочитает краткие ответы",
            conversationID: nil,
            messageID: nil)

        let block = await controller.contextBlock(
            for: "краткие ответы",
            conversationID: UUID(),
            enabled: false,
            contextTokenLimit: 8_192)
        #expect(block == nil)
    }

    @Test func sensitiveExplicitMemoryNeedsConfirmation() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let saved = await controller.rememberExplicit(
            "Мой пароль: hunter2", conversationID: nil, messageID: nil)
        #expect(saved == false)
        #expect(controller.pendingConfirmation != nil)
        #expect(await controller.stats.active == 0)

        await controller.confirmPendingMemory()
        #expect(controller.pendingConfirmation == nil)
        #expect(await controller.stats.active == 1)
    }

    @Test func forgetRequestsConfirmationBeforeDeleting() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = await controller.rememberExplicit(
            "Люблю зелёный чай", conversationID: nil, messageID: nil)

        let hits = await controller.requestForget(query: "зелёный")
        #expect(hits.count == 1)
        #expect(await controller.stats.active == 1)

        await controller.confirmForget()
        #expect(await controller.stats.active == 0)
    }

    @Test func removeSourcesLeavesTheChatIndependent() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }
        let chat = UUID()
        _ = await controller.rememberExplicit(
            "Факт из чата", conversationID: chat, messageID: UUID())
        #expect(await controller.stats.active == 1)

        let deleted = await controller.removeConversationSources(conversationID: chat)
        #expect(deleted == 1)
        #expect(await controller.stats.active == 0)
    }

    @Test func historySearchCitesOtherChatsAndSkipsTheCurrentOne() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let now = Date()
        let older = StoredConversation(
            title: "MLX",
            createdAt: now,
            updatedAt: now,
            messages: [],
            memoryEnabled: true)
        let current = StoredConversation(
            title: "Текущий",
            createdAt: now,
            updatedAt: now,
            messages: [],
            memoryEnabled: true)
        ChatHistoryStore(directory: directory).save([older, current])

        let store = try MemoryStore(directory: directory)
        try await store.insertChunk(
            ConversationChunk(
                conversationID: older.id,
                messageIDs: ["index-0"],
                text: "Пользователь: запускали инференс MLX локально",
                createdAt: now))
        try await store.insertChunk(
            ConversationChunk(
                conversationID: current.id,
                messageIDs: ["index-0"],
                text: "Пользователь: обсуждали инференс в текущем чате",
                createdAt: now))

        let snippets = await controller.searchHistory(
            query: "инференс", excluding: current.id, limit: 4)
        #expect(snippets.count == 1)
        #expect(snippets.first?.conversationID == older.id)
        #expect(snippets.first?.title == "MLX")
        #expect(snippets.first?.text.contains("инференс") == true)
    }

    @Test func toolMemoryProposalRequiresConfirmation() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let outcome = await controller.proposeToolMemory(
            .remember(text: "Люблю зелёный чай"),
            conversationID: nil,
            messageID: nil)
        #expect(outcome == .proposalPending)
        #expect(controller.pendingToolProposal?.text == "Люблю зелёный чай")
        #expect(await controller.stats.active == 0)

        await controller.confirmToolProposal()
        #expect(controller.pendingToolProposal == nil)
        #expect(await controller.stats.active == 1)
    }

    @Test func toolForgetProposalUsesTheExistingConfirmation() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = await controller.rememberExplicit(
            "Люблю зелёный чай",
            conversationID: nil,
            messageID: nil,
            confirmed: true)

        let outcome = await controller.proposeToolMemory(
            .forget(query: "зелёный"),
            conversationID: nil,
            messageID: nil)
        #expect(outcome == .forgetPending(count: 1))
        #expect(controller.pendingForget.count == 1)

        controller.cancelForget()
        #expect(controller.pendingForget.isEmpty)
    }
}

/// The controller must work without MLX in unit tests; extraction is not
/// exercised here, so completions return an empty string.
private final class SilentEngine: InferenceEngineProtocol {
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
