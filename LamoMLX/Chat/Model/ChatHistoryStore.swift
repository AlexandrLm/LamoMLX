import Foundation

/// One message as written to disk. Streaming-only flags are not persisted.
struct StoredChatMessage: Codable {
    let role: String
    let text: String
    let reasoning: String
}

/// Small JSON-backed transcript store. The app has a single conversation, so a
/// file next to the app's support data is enough and avoids a database schema.
struct ChatHistoryStore {
    private let fileURL: URL

    init(fileManager: FileManager = .default) {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? fileManager.temporaryDirectory
        let directory = base.appendingPathComponent("LamoMLX", isDirectory: true)
        self.fileURL = directory.appendingPathComponent("conversation.json")
    }

    func load() -> [StoredChatMessage] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([StoredChatMessage].self, from: data)) ?? []
    }

    func save(_ messages: [StoredChatMessage]) {
        guard !messages.isEmpty else {
            clear()
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(messages)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            #if DEBUG
                print("HISTORY: failed to save conversation: \(error)")
            #endif
        }
    }

    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
