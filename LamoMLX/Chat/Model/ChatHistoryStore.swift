import Foundation

/// One message as written to disk. Streaming-only flags are not persisted.
struct StoredChatMessage: Codable, Equatable, Sendable {
    let role: String
    let text: String
    let reasoning: String
    /// JPEG images attached to the message, base64-encoded by `JSONEncoder`.
    /// Optional so conversations written before image support still decode.
    var images: [Data]? = nil
}

/// One saved chat. Everything needed to reopen it lives in this value, so the
/// store stays a plain JSON file instead of needing a database.
struct StoredConversation: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var messages: [StoredChatMessage]

    init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [StoredChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
    }

    /// ChatGPT-style title: the first line of the first prompt, shortened.
    static func makeTitle(from text: String) -> String {
        let firstLine =
            text.split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? text
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Новый чат" }

        let limit = 48
        guard trimmed.count > limit else { return trimmed }
        let shortened = String(trimmed.prefix(limit))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return shortened + "…"
    }
}

/// JSON-backed history of all conversations. Older builds kept a single
/// `conversation.json`; that file is imported once and removed.
struct ChatHistoryStore {
    private let fileURL: URL
    private let legacyURL: URL

    init(fileManager: FileManager = .default) {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? fileManager.temporaryDirectory
        self.init(
            directory: base.appendingPathComponent("LamoMLX", isDirectory: true)
        )
    }

    init(directory: URL) {
        self.fileURL = directory.appendingPathComponent("conversations.json")
        self.legacyURL = directory.appendingPathComponent("conversation.json")
    }

    func load() -> [StoredConversation] {
        if let data = try? Data(contentsOf: fileURL),
            let stored = try? JSONDecoder().decode([StoredConversation].self, from: data)
        {
            return stored.sorted { $0.updatedAt > $1.updatedAt }
        }

        return migrateLegacyConversation()
    }

    func save(_ conversations: [StoredConversation]) {
        guard !conversations.isEmpty else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(conversations)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            #if DEBUG
                print("HISTORY: failed to save conversations: \(error)")
            #endif
        }
    }

    /// The previous single-chat format becomes one entry in the new history.
    private func migrateLegacyConversation() -> [StoredConversation] {
        guard let data = try? Data(contentsOf: legacyURL),
            let messages = try? JSONDecoder().decode([StoredChatMessage].self, from: data),
            !messages.isEmpty
        else { return [] }

        let modified =
            (try? FileManager.default.attributesOfItem(atPath: legacyURL.path))?[
                .modificationDate
            ] as? Date
        let date = modified ?? Date()
        let prompt = messages.first(where: { $0.role == "user" })?.text ?? ""

        let conversation = StoredConversation(
            title: StoredConversation.makeTitle(from: prompt),
            createdAt: date,
            updatedAt: date,
            messages: messages
        )

        save([conversation])
        try? FileManager.default.removeItem(at: legacyURL)
        return [conversation]
    }
}
