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
        try store.upsert([conversation])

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
        try store.upsert([conversation])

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
        try store.upsert([conversation])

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
        #expect(loaded.first?.messages.map(\.text) == messages.map(\.text))
        #expect(FileManager.default.fileExists(atPath: legacyURL.path) == false)
    }

    @Test func legacyMemoryArchiveIsDeletedAndHistoryKept() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        try store.upsert([StoredConversation(title: "Чат")])
        for name in [
            "memory.sqlite", "memory.sqlite-wal", "memory.sqlite-shm", "memory.sqlite.bak",
            "memory.corrupt-2026-01-01T00-00-00Z-abcd1234.sqlite",
        ] {
            try Data("x".utf8).write(to: directory.appendingPathComponent(name))
        }

        store.removeLegacyMemoryArchive()

        let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(remaining.allSatisfy { !ChatHistoryStore.isLegacyMemoryFile($0) })
        #expect(remaining.contains(ChatHistoryStore.fileName))
        #expect(store.load().count == 1)
    }

    // MARK: - Database

    @Test func onlyTheNamedChatIsDeleted() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let first = StoredConversation(title: "Первый")
        let second = StoredConversation(title: "Второй")
        try store.upsert([first, second])
        try store.delete([first.id])

        #expect(store.load() == [second])
        #expect(ChatHistoryStore(directory: directory).load() == [second])
    }

    @Test func imagesAreFilesSharedBetweenChats() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let image = ChatImage(data: Data([1, 2, 3, 4]), pixelWidth: 2, pixelHeight: 2)
        let chats = ["Первый", "Второй"].map { title in
            StoredConversation(
                title: title,
                messages: [
                    StoredChatMessage(
                        role: "user", text: title, reasoning: "",
                        attachments: [.image(image, name: "photo")])
                ])
        }
        try store.upsert(chats)
        #expect(try mediaFiles(in: directory).count == 1)

        let loaded = try #require(store.load().first?.messages.first?.attachments?.first)
        #expect(loaded.images.first?.data == image.data)
        #expect(loaded.images.first?.pixelWidth == 2)

        // The file outlives the first chat and goes with the last one.
        try store.delete([chats[0].id])
        #expect(try mediaFiles(in: directory).count == 1)
        try store.delete([chats[1].id])
        #expect(try mediaFiles(in: directory).isEmpty)
    }

    @Test func aChatSurvivesALostImage() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        try store.upsert([
            StoredConversation(
                title: "Фото",
                messages: [
                    StoredChatMessage(
                        role: "user", text: "Что тут?", reasoning: "",
                        attachments: [.image(ChatImage(data: Data([9, 9])))])
                ])
        ])
        for name in try mediaFiles(in: directory) {
            try FileManager.default.removeItem(
                at: directory.appendingPathComponent("ChatMedia").appendingPathComponent(name))
        }

        #expect(store.load().first?.messages.first?.text == "Что тут?")
    }

    @Test func aDamagedDatabaseIsSetAside() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        try Data(repeating: 0x7A, count: 8_192).write(
            to: directory.appendingPathComponent(ChatHistoryStore.fileName))

        let store = ChatHistoryStore(directory: directory)
        #expect(store.storageError == nil)
        #expect(store.load().isEmpty)
        try store.upsert([StoredConversation(title: "Новый")])
        #expect(store.load().count == 1)

        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(names.contains { $0.hasPrefix("chats.corrupt-") })
    }

    @Test func draftsRoundTripAndGoWithTheirChat() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let chat = StoredConversation(title: "Чат")
        let draft = ChatDraft(
            text: "Не отправлено", attachments: [.image(ChatImage(data: Data([5, 6])))])
        try store.apply([.upsert(chat), .draft(key: chat.id.uuidString, draft)])
        #expect(store.loadDrafts() == [chat.id.uuidString: draft])

        try store.delete([chat.id])
        #expect(store.loadDrafts().isEmpty)
        #expect(try mediaFiles(in: directory).isEmpty)
    }

    @Test func historyWriterCoalescesToTheLatestState() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let writer = ChatHistoryWriter(store: store, delay: .seconds(30))
        var chat = StoredConversation(title: "Первый")
        let removed = StoredConversation(title: "Удалённый")

        await writer.schedule(chat.id, chat)
        await writer.schedule(removed.id, removed)
        chat.title = "Второй"
        await writer.schedule(chat.id, chat)
        await writer.schedule(removed.id, nil)
        #expect(store.load().isEmpty)

        await writer.flush()
        #expect(store.load() == [chat])
    }

    // MARK: - Import from JSON

    @Test func jsonHistoryMovesIntoTheDatabase() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        var old = StoredConversation(
            title: "Старый",
            messages: [StoredChatMessage(role: "user", text: "Фото", reasoning: "")])
        old.messages[0].images = [Data([1, 2, 3])]
        let fileURL = directory.appendingPathComponent("conversations.json")
        try JSONEncoder().encode([old]).write(to: fileURL)
        try JSONEncoder().encode([old]).write(to: fileURL.appendingPathExtension("bak"))

        let loaded = try #require(ChatHistoryStore(directory: directory).load().first)
        #expect(loaded.id == old.id)
        #expect(loaded.messages[0].images == nil)
        #expect(loaded.messages[0].attachments?.first?.images.first?.data == Data([1, 2, 3]))

        // The JSON file stays as a safety copy but is not read again.
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        #expect(names.contains("conversations.imported.json"))
        #expect(!names.contains("conversations.json"))
        #expect(!names.contains("conversations.json.bak"))
        #expect(ChatHistoryStore(directory: directory).load().count == 1)
    }

    @Test func importKeepsTheNewerCopy() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let old = StoredConversation(
            title: "Старое имя", updatedAt: Date(timeIntervalSince1970: 1_000))
        var new = old
        new.title = "Новое имя"
        new.updatedAt = Date(timeIntervalSince1970: 2_000)
        try ChatHistoryStore(directory: directory).upsert([new])
        try JSONEncoder().encode([old]).write(
            to: directory.appendingPathComponent("conversations.json"))

        #expect(ChatHistoryStore(directory: directory).load() == [new])
    }

    @Test func anUnreadableJSONFallsBackToItsBackup() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let chat = StoredConversation(title: "Из копии")
        let fileURL = directory.appendingPathComponent("conversations.json")
        try Data("{ not json".utf8).write(to: fileURL)
        try JSONEncoder().encode([chat]).write(to: fileURL.appendingPathExtension("bak"))

        #expect(ChatHistoryStore(directory: directory).load() == [chat])
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(names.contains { $0.hasPrefix("conversations.corrupt-") })
    }

    private func mediaFiles(in directory: URL) throws -> [String] {
        let media = directory.appendingPathComponent("ChatMedia")
        guard FileManager.default.fileExists(atPath: media.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: media.path)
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
                    metrics: .sample(speed: 40, tokens: 42, modelID: "model", reasoning: 0.4)
                ),
            ]
        )

        let store = ChatHistoryStore(directory: directory)
        try store.upsert([conversation])

        let loaded = store.load()
        #expect(loaded == [conversation])
        #expect(loaded.first?.messages.last?.toolActivities == [activity])
        #expect(loaded.first?.messages.last?.metrics?.generatedTokens == 42)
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
