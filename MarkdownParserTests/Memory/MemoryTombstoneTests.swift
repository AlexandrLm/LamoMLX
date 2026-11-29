import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct MemoryTombstoneTests {
    @Test func manualDeleteBlocksRepeatedExtraction() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXMemoryTombstoneTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let controller = MemoryController(
            engine: SilentEngine(),
            historyStore: ChatHistoryStore(directory: directory))
        let candidate = MemoryExtractionCandidate(
            kind: .semantic,
            subject: "я",
            predicate: "любит",
            object: "кофе без сахара",
            importance: 0.6,
            confidence: 0.8,
            quote: "люблю кофе без сахара",
            text: "Пользователь любит кофе без сахара")

        await controller.save([candidate], conversationID: nil)
        let saved = await controller.memories()
        let fact = try #require(saved.first)
        #expect(saved.count == 1)

        await controller.delete(id: fact.id)
        #expect(await controller.memories().isEmpty)

        await controller.save([candidate], conversationID: nil)
        #expect(await controller.memories().isEmpty)

        let store = try #require(controller.store)
        let lateWrite = try await store.saveExtracted(
            fact, source: MemorySource(memoryID: fact.id, quote: candidate.quote),
            decision: .insert, tombstoneKey: MemoryContentHash.hash(fact.normalizedText))
        #expect(lateWrite == .tombstoned)
        try await store.deleteAll()
        await controller.save([candidate], conversationID: nil)
        #expect(await controller.memories().count == 1)
    }
}
