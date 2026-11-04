import Foundation
import Testing

@testable import LamoMLX

struct MemoryMigrationTests {
    @Test func reopeningTheDatabaseKeepsMemories() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let item = MemoryItem(kind: .semantic, text: "Постоянный факт")
        do {
            let store = try MemoryStore(directory: directory)
            try await store.insert(item, sources: [])
        }

        let reopened = try MemoryStore(directory: directory)
        #expect(try await reopened.memory(id: item.id)?.text == item.text)
        #expect(try await reopened.searchFTS("постоянный").count == 1)
    }

    @Test func corruptFileIsQuarantinedInsteadOfDeleted() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let fileURL = directory.appendingPathComponent("memory.sqlite")
        try Data("this is not a sqlite database".utf8).write(to: fileURL)

        let store = try MemoryStore(directory: directory)
        try await store.insert(
            MemoryItem(kind: .semantic, text: "Новая база работает"), sources: [])
        #expect(try await store.searchFTS("новая").count == 1)

        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)
        #expect(
            files.contains {
                $0.lastPathComponent.hasPrefix("memory.corrupt-")
                    && $0.pathExtension == "sqlite"
            })
    }

    @Test func deletedConversationRemovesItsQueuedJobs() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MemoryStore(directory: directory)
        let conversationID = UUID()

        try await store.enqueue(
            MemoryJob(
                conversationID: conversationID,
                kind: .extraction,
                payload: #"{"messageIDs":[]}"#))
        _ = try await store.removeSources(conversationID: conversationID)

        #expect(try await store.pendingJobCount() == 0)
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXMemoryMigrationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true)
        return url
    }
}
