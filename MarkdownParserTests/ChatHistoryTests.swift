import Foundation
import Testing

@testable import LamoMLX

struct ChatHistoryTests {
    @Test func titleUsesTheFirstLine() {
        #expect(StoredConversation.makeTitle(from: "  Привет!\nВторая строка") == "Привет!")
        #expect(StoredConversation.makeTitle(from: "   ") == "Новый чат")
    }

    @Test func titleIsShortened() {
        let title = StoredConversation.makeTitle(from: String(repeating: "а", count: 80))
        #expect(title.hasSuffix("…"))
        #expect(title.count == 49)
    }

    @Test func conversationsRoundTrip() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let conversation = StoredConversation(
            title: "Первый вопрос",
            createdAt: date,
            updatedAt: date,
            messages: [
                StoredChatMessage(role: "user", text: "Первый вопрос", reasoning: ""),
                StoredChatMessage(role: "assistant", text: "Ответ", reasoning: "Мысли"),
            ]
        )

        let store = ChatHistoryStore(directory: directory)
        store.save([conversation])

        #expect(store.load() == [conversation])
    }

    @Test func legacyConversationIsImported() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let messages = [
            StoredChatMessage(role: "user", text: "Старый вопрос", reasoning: ""),
            StoredChatMessage(role: "assistant", text: "Старый ответ", reasoning: ""),
        ]
        let legacyURL = directory.appendingPathComponent("conversation.json")
        try JSONEncoder().encode(messages).write(to: legacyURL)

        let store = ChatHistoryStore(directory: directory)
        let loaded = store.load()

        #expect(loaded.count == 1)
        #expect(loaded.first?.title == "Старый вопрос")
        #expect(loaded.first?.messages == messages)
        #expect(FileManager.default.fileExists(atPath: legacyURL.path) == false)
    }

    @Test func emptyHistoryIsSavedAsNoFile() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        store.save([
            StoredConversation(
                title: "Чат",
                messages: [StoredChatMessage(role: "user", text: "Привет", reasoning: "")]
            )
        ])
        store.save([])

        #expect(store.load().isEmpty)
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
