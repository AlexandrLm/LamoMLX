import Foundation
import os

/// Reads the history files of builds before the SQLite store:
/// `conversations.json` with its `.bak`, and the single-chat
/// `conversation.json` before that. Nothing is written in this format now.
nonisolated struct ChatHistoryJSONArchive {
    let directory: URL

    private var fileURL: URL { directory.appendingPathComponent("conversations.json") }
    private var backupURL: URL { fileURL.appendingPathExtension("bak") }
    private var singleChatURL: URL { directory.appendingPathComponent("conversation.json") }
    private var importedURL: URL {
        directory.appendingPathComponent("conversations.imported.json")
    }

    func load() -> [StoredConversation] {
        let manager = FileManager.default
        if manager.fileExists(atPath: fileURL.path) {
            if let chats = decode(fileURL) { return chats }
            // Keep unreadable bytes under a dated name and use the previous
            // good copy, which is one save behind.
            quarantine()
        }
        if let chats = decode(backupURL) { return chats }
        return loadSingleChat()
    }

    /// Puts the imported files aside; `removeImported` deletes them later.
    func markImported() {
        let manager = FileManager.default
        for source in [fileURL, backupURL, singleChatURL]
        where manager.fileExists(atPath: source.path) {
            if source == backupURL, manager.fileExists(atPath: importedURL.path) {
                try? manager.removeItem(at: source)
                continue
            }
            try? manager.removeItem(at: importedURL)
            do {
                try manager.moveItem(at: source, to: importedURL)
                // The lifetime counts from the import, not from the last chat.
                try manager.setAttributes(
                    [.modificationDate: Date()], ofItemAtPath: importedURL.path)
            } catch {
                AppLog.history.error("Archive was not moved: \(error, privacy: .public)")
            }
        }
    }

    func removeImported(olderThan lifetime: TimeInterval) {
        let manager = FileManager.default
        guard
            let attributes = try? manager.attributesOfItem(atPath: importedURL.path),
            let imported = attributes[.modificationDate] as? Date,
            Date().timeIntervalSince(imported) > lifetime
        else { return }
        try? manager.removeItem(at: importedURL)
    }

    private func decode(_ url: URL) -> [StoredConversation]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([StoredConversation].self, from: data)
    }

    private func quarantine() {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let suffix = UUID().uuidString.prefix(8)
        try? FileManager.default.moveItem(
            at: fileURL,
            to: directory.appendingPathComponent("conversations.corrupt-\(stamp)-\(suffix).json"))
    }

    /// The first format held one chat as a bare list of messages.
    private func loadSingleChat() -> [StoredConversation] {
        guard let data = try? Data(contentsOf: singleChatURL),
            let messages = try? JSONDecoder().decode([StoredChatMessage].self, from: data),
            !messages.isEmpty
        else { return [] }
        let attributes = try? FileManager.default.attributesOfItem(atPath: singleChatURL.path)
        let date = attributes?[.modificationDate] as? Date ?? Date()
        let prompt = messages.first(where: { $0.role == "user" })?.text ?? ""
        return [
            StoredConversation(
                title: StoredConversation.makeTitle(from: prompt),
                createdAt: date, updatedAt: date, messages: messages)
        ]
    }
}
