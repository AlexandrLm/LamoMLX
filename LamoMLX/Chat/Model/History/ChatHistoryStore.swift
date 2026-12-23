import Foundation
import os

/// One message as written to disk. Streaming-only flags are not persisted.
nonisolated struct StoredChatMessage: Codable, Equatable, Sendable {
    let role: String
    let text: String
    let reasoning: String
    /// JPEG images attached to the message, base64-encoded by `JSONEncoder`.
    /// Optional so conversations written before image support still decode.
    var images: [Data]? = nil
    /// Tool calls shown under the answer. Optional for backward compatibility.
    var toolActivities: [ToolActivity]? = nil
    /// A turn that ended without an answer or hit the token budget keeps its
    /// notice after reopening the chat.
    var endedWithoutAnswer: Bool? = nil
    var stopReason: String? = nil
    var generatedTokens: Int? = nil
    /// Stable id used by memory provenance. Optional so conversations written
    /// before memory support still decode.
    var id: UUID? = nil
    /// Text/code, photo and PDF attachments with everything needed to replay
    /// them. Kept after `id` so older memberwise call sites keep compiling.
    var attachments: [ChatAttachment]? = nil
}

/// One saved chat. Everything needed to reopen it lives in this value, so the
/// store stays a plain JSON file instead of needing a database.
nonisolated struct StoredConversation: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var messages: [StoredChatMessage]
    /// Virtual mini-app folder for this chat. Optional so conversations saved
    /// before mini-app projects still decode.
    var miniApp: MiniAppProject? = nil
    /// Sticky chat/code choice. Optional so old JSON decodes as `.chat`.
    var agentMode: String? = nil
    /// Optional so files written before versioning still decode.
    var schemaVersion: Int? = 2
    /// Summary of the turns that no longer fit the model's window.
    var contextSummary: String? = nil
    /// First message the model reads verbatim; see `ChatModel.contextStartID`.
    var contextStartID: UUID? = nil
    /// The title was made from the first line of the prompt and may still be
    /// replaced by one the model writes. Nil in older files: keep their title.
    var titleIsProvisional: Bool? = nil

    init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [StoredChatMessage] = [],
        miniApp: MiniAppProject? = nil,
        agentMode: String? = nil,
        schemaVersion: Int? = 2,
        contextSummary: String? = nil,
        contextStartID: UUID? = nil,
        titleIsProvisional: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
        self.miniApp = miniApp
        self.agentMode = agentMode
        self.schemaVersion = schemaVersion
        self.contextSummary = contextSummary
        self.contextStartID = contextStartID
        self.titleIsProvisional = titleIsProvisional
    }

    /// ChatGPT-style title: the first line of the first prompt, shortened.
    static func makeTitle(from text: String) -> String {
        let firstLine =
            text.split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? text
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return String(localized: "Новый чат") }

        let limit = 48
        guard trimmed.count > limit else { return trimmed }
        let shortened = String(trimmed.prefix(limit))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return shortened + "…"
    }
}

nonisolated struct TextOnlyChatMessage: Decodable, Sendable {
    let id: UUID?
    let role: String
    let text: String
}

private nonisolated struct TextOnlyConversation: Decodable {
    let id: UUID
    let messages: [TextOnlyChatMessage]
}

/// JSON-backed history of all conversations. Older builds kept a single
/// `conversation.json`; that file is imported once and removed.
nonisolated struct ChatHistoryStore: Sendable {
    /// Serializes reads and writes across actors, threads and store copies.
    /// `save` moves the live file aside before writing the new one; a reader
    /// that slipped into that window used to see the backup as the latest
    /// history and could even write the stale snapshot back. The lock is
    /// recursive because a first load can save a migrated legacy chat.
    private static let ioLock = NSRecursiveLock()

    /// Shared directory for app data (`Application Support/LamoMLX` or a test
    /// temporary directory).
    let directory: URL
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
        self.directory = directory
        self.fileURL = directory.appendingPathComponent("conversations.json")
        self.legacyURL = directory.appendingPathComponent("conversation.json")
    }

    func load() -> [StoredConversation] {
        Self.ioLock.lock()
        defer { Self.ioLock.unlock() }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            if let backup = readBackup() {
                try? backup.data.write(to: fileURL, options: .atomic)
                return backup.conversations
            }
            return migrateLegacyConversation()
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let stored = try JSONDecoder().decode([StoredConversation].self, from: data)
            return stored.sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            // An unreadable file must never be treated as "no history": the
            // next save would overwrite the only copy of every chat. Keep the
            // bytes under a dated name and fall back to the previous good
            // copy, which is one save behind.
            quarantineCorruptFile()
            return recoverBackup()
        }
    }

    /// Reads only message IDs, roles and text for one conversation without
    /// allocating attachment or base64 image buffers across the whole archive.
    func loadTextMessages(conversationID: UUID) -> [TextOnlyChatMessage]? {
        Self.ioLock.lock()
        defer { Self.ioLock.unlock() }

        let targetURL =
            FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : backupURL
        guard let data = try? Data(contentsOf: targetURL),
            let stored = try? JSONDecoder().decode([TextOnlyConversation].self, from: data)
        else { return nil }
        return stored.first(where: { $0.id == conversationID })?.messages
    }

    /// Restores the `.bak` file written before the last save. A crash during a
    /// write used to leave the app with an empty history even though a readable
    /// copy existed next to the damaged file.
    private func recoverBackup() -> [StoredConversation] {
        guard let backup = readBackup() else { return [] }
        try? backup.data.write(to: fileURL, options: .atomic)
        return backup.conversations
    }

    private func readBackup() -> (conversations: [StoredConversation], data: Data)? {
        guard let data = try? Data(contentsOf: backupURL),
            let stored = try? JSONDecoder().decode([StoredConversation].self, from: data)
        else { return nil }
        return (stored.sorted { $0.updatedAt > $1.updatedAt }, data)
    }

    func save(_ conversations: [StoredConversation]) {
        Self.ioLock.lock()
        defer { Self.ioLock.unlock() }

        let fileManager = FileManager.default

        guard !conversations.isEmpty else {
            // An explicit empty save is different from a lost main file: do
            // not let `.bak` resurrect chats the user just deleted.
            try? fileManager.removeItem(at: backupURL)
            try? fileManager.removeItem(at: fileURL)
            return
        }

        do {
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(conversations)
            backupCurrentFile()
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.history.error(
                "Failed to save conversations: \(error, privacy: .public)")
        }
    }

    private var backupURL: URL {
        fileURL.appendingPathExtension("bak")
    }

    /// Moves the last good file aside before replacing or removing it. A move
    /// avoids duplicating the potentially large history; if the new write
    /// fails, `load()` finds the backup when the main file is absent.
    private func backupCurrentFile() {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        try? fileManager.removeItem(at: backupURL)
        try? fileManager.moveItem(at: fileURL, to: backupURL)
    }

    /// Moves an undecodable file out of the way instead of deleting it, so the
    /// app can start a fresh history without destroying recoverable data.
    private func quarantineCorruptFile() {
        let fileManager = FileManager.default
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let suffix = UUID().uuidString.prefix(8)
        let destination = fileURL.deletingLastPathComponent()
            .appendingPathComponent("conversations.corrupt-\(stamp)-\(suffix).json")
        try? fileManager.moveItem(at: fileURL, to: destination)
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

    /// Earlier builds kept a passive memory archive in `memory.sqlite` next
    /// to the history: excerpts of past chats and facts extracted from them.
    /// The feature is gone, so its database, WAL files, backup and any
    /// quarantined copies are deleted instead of lingering on disk. Missing
    /// files are the normal case and cost one directory listing.
    func removeLegacyMemoryArchive() {
        let manager = FileManager.default
        guard
            let names = try? manager.contentsOfDirectory(atPath: directory.path)
        else { return }
        for name in names where Self.isLegacyMemoryFile(name) {
            try? manager.removeItem(at: directory.appendingPathComponent(name))
        }
        for key in Self.legacyMemoryDefaultsKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static let legacyMemoryDefaultsKeys = ["memorySettings.v1", "memoryFlags.v1"]

    static func isLegacyMemoryFile(_ name: String) -> Bool {
        name.hasPrefix("memory.sqlite") || name.hasPrefix("memory.corrupt-")
    }
}
import Foundation

/// Serializes history writes away from the main actor. Snapshots are cheap
/// value copies; JSON encoding, the backup copy and the atomic write happen
/// here. Saves inside the debounce window collapse into the latest snapshot.
actor ChatHistoryWriter {
    private let store: ChatHistoryStore
    private let delay: Duration
    private var pending: [StoredConversation]?
    private var writeTask: Task<Void, Never>?

    init(store: ChatHistoryStore, delay: Duration = .milliseconds(500)) {
        self.store = store
        self.delay = delay
    }

    func schedule(_ conversations: [StoredConversation]) {
        pending = conversations
        guard writeTask == nil else { return }

        writeTask = Task {
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            writePending()
        }
    }

    /// Writes the latest snapshot immediately. Cancelling the delayed task
    /// avoids a second write of the same or an older snapshot.
    func flush() {
        writeTask?.cancel()
        writeTask = nil
        writePending()
    }

    private func writePending() {
        guard let snapshot = pending else { return }
        pending = nil
        store.save(snapshot)
    }
}
