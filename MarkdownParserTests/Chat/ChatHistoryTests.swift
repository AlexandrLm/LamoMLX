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

    @Test func miniAppProjectRoundTrips() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let html = try #require(
            MiniAppFile(path: "index.html", content: "<main>Hi</main>"))
        let js = try #require(
            MiniAppFile(path: "app.js", content: "console.log('hi')"))
        let project = MiniAppProject(files: [html, js])
        let conversation = StoredConversation(
            title: "Проект",
            messages: [
                StoredChatMessage(role: "user", text: "Сделай приложение", reasoning: ""),
                StoredChatMessage(role: "assistant", text: "Готово", reasoning: ""),
            ],
            miniApp: project
        )

        let store = ChatHistoryStore(directory: directory)
        store.save([conversation])

        let loaded = store.load()
        #expect(loaded == [conversation])
        #expect(loaded.first?.miniApp == project)
    }

    @Test func agentModeRoundTripsAndOlderChatsDecodeAsNil() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let conversation = StoredConversation(
            title: "Код",
            agentMode: AgentMode.code.rawValue)
        let store = ChatHistoryStore(directory: directory)
        store.save([conversation])

        #expect(store.load().first?.agentMode == AgentMode.code.rawValue)
        #expect(StoredConversation(title: "Старый").agentMode == nil)
    }

    @Test func oldConversationWithoutAgentModeDecodes() throws {
        let json = """
            [{"id":"00000000-0000-0000-0000-000000000001",
              "title":"Старый",
              "createdAt":0,
              "updatedAt":0,
              "messages":[]}]
            """
        let decoded = try JSONDecoder().decode(
            [StoredConversation].self, from: Data(json.utf8))
        #expect(decoded.first?.agentMode == nil)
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

    @Test func legacyMemoryArchiveIsDeletedAndHistoryKept() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        store.save([
            StoredConversation(
                title: "Чат", createdAt: Date(), updatedAt: Date(),
                messages: [StoredChatMessage(role: "user", text: "Чат", reasoning: "")])
        ])
        let legacy = [
            "memory.sqlite", "memory.sqlite-wal", "memory.sqlite-shm", "memory.sqlite.bak",
            "memory.corrupt-2026-01-01T00-00-00Z-abcd1234.sqlite",
        ]
        for name in legacy {
            try Data("x".utf8).write(to: directory.appendingPathComponent(name))
        }

        store.removeLegacyMemoryArchive()

        let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(remaining.allSatisfy { !ChatHistoryStore.isLegacyMemoryFile($0) })
        #expect(remaining.contains("conversations.json"))
        #expect(store.load().count == 1)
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

    @Test func corruptFileIsQuarantinedInsteadOfOverwritten() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let fileURL = directory.appendingPathComponent("conversations.json")
        try Data("{ not json".utf8).write(to: fileURL)

        let store = ChatHistoryStore(directory: directory)
        #expect(store.load().isEmpty)
        #expect(FileManager.default.fileExists(atPath: fileURL.path) == false)

        let quarantined = try FileManager.default
            .contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix("conversations.corrupt-") }
        #expect(quarantined.count == 1)

        // A later save writes a fresh file and leaves the quarantined copy alone.
        store.save([StoredConversation(title: "Новый чат")])
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .filter { $0.hasPrefix("conversations.corrupt-") }
                .count == 1
        )
    }

    @Test func corruptFileFallsBackToBackup() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let first = StoredConversation(title: "Первый")
        store.save([first])
        store.save([StoredConversation(title: "Второй")])

        let fileURL = directory.appendingPathComponent("conversations.json")
        try Data("{ not json".utf8).write(to: fileURL)

        #expect(store.load() == [first])
        let restored = try JSONDecoder().decode(
            [StoredConversation].self, from: Data(contentsOf: fileURL))
        #expect(restored == [first])
    }

    @Test func historyWriterCoalescesToLatestSnapshot() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let writer = ChatHistoryWriter(store: store, delay: .seconds(30))
        let first = StoredConversation(title: "Первый")
        let second = StoredConversation(title: "Второй")

        await writer.schedule([first])
        await writer.schedule([second])
        #expect(store.load().isEmpty)

        await writer.flush()
        #expect(store.load() == [second])
    }

    @Test func missingMainFileRestoresBackup() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let first = StoredConversation(title: "Первый")
        store.save([first])
        store.save([StoredConversation(title: "Второй")])

        try FileManager.default.removeItem(
            at: directory.appendingPathComponent("conversations.json"))

        #expect(store.load() == [first])
        #expect(
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent("conversations.json").path))
    }

    @Test func saveKeepsPreviousFileAsBackup() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let first = StoredConversation(title: "Первый")
        let second = StoredConversation(title: "Второй")
        store.save([first])
        store.save([second])

        let backupURL = directory.appendingPathComponent("conversations.json.bak")
        let backup = try JSONDecoder().decode(
            [StoredConversation].self,
            from: Data(contentsOf: backupURL)
        )
        #expect(backup == [first])
        #expect(store.load() == [second])
    }

    @Test func toolActivitiesAndStopReasonRoundTrip() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let activity = ToolActivity(
            id: UUID(),
            name: "web_search",
            detail: "погода · DuckDuckGo",
            state: .finished,
            sources: [
                ToolSource(title: "Погода", url: "https://example.com/weather")
            ]
        )
        let conversation = StoredConversation(
            title: "С инструментом",
            messages: [
                StoredChatMessage(role: "user", text: "Погода?", reasoning: ""),
                StoredChatMessage(
                    role: "assistant",
                    text: "Солнечно",
                    reasoning: "Нашёл прогноз",
                    toolActivities: [activity],
                    endedWithoutAnswer: nil,
                    stopReason: InferenceInfo.StopReason.length.rawValue,
                    generatedTokens: 42
                ),
            ]
        )

        let store = ChatHistoryStore(directory: directory)
        store.save([conversation])

        let loaded = store.load()
        #expect(loaded == [conversation])
        #expect(loaded.first?.messages.last?.toolActivities == [activity])
        #expect(loaded.first?.messages.last?.generatedTokens == 42)
        #expect(loaded.first?.messages.last?.stopReason == "length")
    }

    @Test func oldToolActivityWithoutSourcesDecodes() throws {
        let json = """
            {"id":"00000000-0000-0000-0000-000000000001",
             "name":"web_search","detail":"погода","state":"finished"}
            """
        let activity = try JSONDecoder().decode(
            ToolActivity.self, from: Data(json.utf8))
        #expect(activity.detail == "погода")
        #expect(activity.sources == nil)
    }

    @Test func legacyMessagesDecodeWithoutNewFields() throws {
        let json = """
            [{"role":"user","text":"Привет","reasoning":""}]
            """
        let messages = try JSONDecoder().decode(
            [StoredChatMessage].self, from: Data(json.utf8))
        #expect(messages.first?.text == "Привет")
        #expect(messages.first?.toolActivities == nil)
        #expect(messages.first?.stopReason == nil)
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
