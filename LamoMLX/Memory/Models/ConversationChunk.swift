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
    /// User and assistant parts kept separately so the keyword channel can
    /// weight the user's own words higher than a long answer.
    var userText: String
    var assistantText: String
    var normalizedText: String
    var createdAt: Date
    /// Position of the first message in the source conversation. Backfilled
    /// chunks of one chat share `createdAt`, so retention uses `seq` to remove
    /// the oldest turns instead of an arbitrary id order.
    var seq: Int

    init(
        id: UUID = UUID(),
        conversationID: UUID,
        messageIDs: [String],
        text: String,
        userText: String? = nil,
        assistantText: String? = nil,
        normalizedText: String? = nil,
        createdAt: Date = Date(),
        seq: Int? = nil
    ) {
        self.id = id
        self.conversationID = conversationID
        self.messageIDs = messageIDs
        self.text = text
        let parts = userText == nil || assistantText == nil
            ? ConversationChunkBuilder.parts(of: text)
            : (user: "", assistant: "")
        self.userText = userText ?? parts.user
        self.assistantText = String(
            (assistantText ?? parts.assistant)
                .prefix(ConversationChunkBuilder.maxAssistantCharacters))
        self.normalizedText = normalizedText ?? MemoryTextNormalizer.normalize(text)
        self.createdAt = createdAt
        self.seq = seq ?? ConversationChunkBuilder.sequence(of: messageIDs)
    }
}

nonisolated struct ChunkSearchHit: Sendable {
    var chunk: ConversationChunk
    var rawBM25: Double
}

nonisolated enum ConversationChunkBuilder {
    static let maxCharacters = 2_400
    static let maxAssistantCharacters = 600
    static let messagesPerChunk = 500
    /// Bounds the on-device index without losing the recent part of a long
    /// conversation. Older excerpts remain available in `conversations.json`.
    static let maxChunksPerConversation = 500
    /// The per-chat cap still allows an unbounded number of chats. This global
    /// ceiling keeps the searchable index and its FTS mirror small.
    static let maxChunksTotal = 20_000

    /// Splits legacy text into roles and preserves continuation lines.
    /// Unlabelled text starts in the user column.
    static func parts(of text: String) -> (user: String, assistant: String) {
        var userLines: [String] = []
        var assistantLines: [String] = []
        var isAssistant = false
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var body = line
            if line.hasPrefix("User: ") || line == "User:" {
                isAssistant = false
                body = line.dropFirst("User: ".count)
            } else if line.hasPrefix("Assistant: ") || line == "Assistant:" {
                isAssistant = true
                body = line.dropFirst("Assistant: ".count)
            }
            if isAssistant {
                assistantLines.append(String(body))
            } else {
                userLines.append(String(body))
            }
        }
        return (
            userLines.joined(separator: "\n"),
            assistantLines.joined(separator: "\n"))
    }

    /// Smallest `index-N` in the message key list. Non-legacy keys and an
    /// unparsable list fall back to zero.
    static func sequence(of messageIDs: [String]) -> Int {
        messageIDs.compactMap { key -> Int? in
            guard key.hasPrefix("index-"),
                let index = Int(key.dropFirst("index-".count)), index >= 0
            else { return nil }
            return index
        }.min() ?? 0
    }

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
        var userParts: [String] = []
        var assistantParts: [String] = []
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

            // A chunk is raw dialogue, so it never passed the extraction
            // filter. Mask secrets before the text is normalized, hashed and
            // mirrored into FTS.
            let label = entry.role == .user ? "User" : "Assistant"
            let prefix = "\(label): "
            let separatorLength = lines.isEmpty ? 0 : 1
            let remaining = maxCharacters - used - separatorLength - prefix.count
            guard remaining > 0 else { break }
            text = MemoryRedactor.redact(text).text
            let truncated = text.count > remaining
            if truncated {
                guard remaining + prefix.count > 32 else { break }
                text = String(text.prefix(remaining))
            }
            lines.append(prefix + text)
            keys.append(entry.key)
            used += separatorLength + prefix.count + text.count
            switch entry.role {
            case .user: userParts.append(text)
            case .assistant: assistantParts.append(text)
            }
            if truncated { break }
        }

        guard !lines.isEmpty else { return nil }
        return ConversationChunk(
            conversationID: conversationID,
            messageIDs: keys,
            text: lines.joined(separator: "\n"),
            userText: userParts.joined(separator: "\n"),
            assistantText: assistantParts.joined(separator: "\n"),
            createdAt: createdAt)
    }
}
