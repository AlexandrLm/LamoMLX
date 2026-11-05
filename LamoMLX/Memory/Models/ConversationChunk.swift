import Foundation

/// One searchable fragment of a past conversation. Chunks are written without
/// an LLM, so even a one-exchange chat is remembered. They are the second
/// memory channel: raw relevant dialogue, not a distilled fact.
nonisolated struct ConversationChunk: Identifiable, Equatable, Sendable {
    var id: UUID
    var conversationID: UUID
    /// Stable message keys: UUID for new history, `index-N` for legacy messages
    /// that predate the optional `StoredChatMessage.id`.
    var messageIDs: [String]
    var text: String
    var normalizedText: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        conversationID: UUID,
        messageIDs: [String],
        text: String,
        normalizedText: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.conversationID = conversationID
        self.messageIDs = messageIDs
        self.text = text
        self.normalizedText = normalizedText ?? MemoryTextNormalizer.normalize(text)
        self.createdAt = createdAt
    }
}

nonisolated struct ChunkSearchHit: Sendable {
    var chunk: ConversationChunk
    var rawBM25: Double
}

nonisolated enum ConversationChunkBuilder {
    static let maxCharacters = 2_400
    static let messagesPerChunk = 500
    /// Bounds the on-device index without losing the recent part of a long
    /// conversation. Older excerpts remain available in `conversations.json`.
    static let maxChunksPerConversation = 500
    /// The per-chat cap still allows an unbounded number of chats. This global
    /// ceiling keeps the searchable index and its FTS mirror small.
    static let maxChunksTotal = 20_000

    /// The last user turn plus every assistant message after it. Returns nil
    /// when there is no answer yet, so a stopped/empty turn is not indexed.
    static func liveChunk(
        conversationID: UUID,
        messages: [ChatMessage],
        now: Date = Date()
    ) -> ConversationChunk? {
        guard let userIndex = messages.lastIndex(where: { $0.role == .user })
        else { return nil }
        let turn = Array(messages[userIndex...])
        guard turn.contains(where: { $0.role == .assistant && !$0.text.isEmpty })
        else { return nil }

        let entries = turn.enumerated().map { offset, message in
            ChunkEntry(
                key: "index-\(userIndex + offset)",
                role: message.role,
                text: message.text,
                hasImages: !message.visionImages.isEmpty,
                attachmentName: message.attachments.first {
                    $0.kind != .image
                }?.name)
        }
        return make(
            conversationID: conversationID,
            entries: entries,
            createdAt: now)
    }

    /// Builds chunks from a stored conversation for the backfill pass.
    /// `processedCount` is the number of source messages covered by the
    /// returned chunks, so the next pass resumes at a turn boundary.
    static func storedChunks(
        for conversation: StoredConversation,
        startingAt start: Int,
        limit: Int = messagesPerChunk
    ) -> (chunks: [ConversationChunk], processedCount: Int) {
        let messages = conversation.messages
        var index = min(max(0, start), messages.count)
        var chunks: [ConversationChunk] = []

        while index < messages.count, chunks.count < limit {
            var entries: [ChunkEntry] = []
            // A turn starts at a user message; an assistant-only group is
            // allowed for imported histories that begin mid-conversation.
            repeat {
                let message = messages[index]
                entries.append(
                    ChunkEntry(
                        key: "index-\(index)",
                        role: message.role == "user" ? .user : .assistant,
                        text: message.text,
                        hasImages: !(message.attachments ?? []).allSatisfy {
                            $0.images.isEmpty
                        } || !(message.images?.isEmpty ?? true),
                        attachmentName: message.attachments?.first {
                            $0.kind != .image
                        }?.name))
                index += 1
            } while index < messages.count
                && messages[index].role != "user"

            if let chunk = make(
                conversationID: conversation.id,
                entries: entries,
                createdAt: conversation.updatedAt)
            {
                chunks.append(chunk)
            }
        }

        return (chunks, index)
    }

    private struct ChunkEntry {
        let key: String
        let role: ChatMessage.Role
        let text: String
        let hasImages: Bool
        let attachmentName: String?
    }

    private static func make(
        conversationID: UUID,
        entries: [ChunkEntry],
        createdAt: Date
    ) -> ConversationChunk? {
        var lines: [String] = []
        var keys: [String] = []
        var used = 0

        for entry in entries {
            var text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                if let name = entry.attachmentName {
                    text = "[file: \(name)]"
                } else if entry.hasImages {
                    text = "[image]"
                }
            }
            guard !text.isEmpty else { continue }

            let label = entry.role == .user ? "User" : "Assistant"
            let line = "\(label): \(text)"
            if used + line.count > maxCharacters {
                let remaining = maxCharacters - used
                guard remaining > 32 else { break }
                lines.append(String(line.prefix(remaining)))
                keys.append(entry.key)
                used += remaining
                break
            }
            lines.append(line)
            keys.append(entry.key)
            used += line.count + 1
        }

        guard !lines.isEmpty else { return nil }
        return ConversationChunk(
            conversationID: conversationID,
            messageIDs: keys,
            text: lines.joined(separator: "\n"),
            createdAt: createdAt)
    }
}
