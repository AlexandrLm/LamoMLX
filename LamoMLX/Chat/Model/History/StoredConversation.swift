import Foundation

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
    /// All that chats older than `metrics` know about an answer.
    var generatedTokens: Int? = nil
    /// Stable id used by memory provenance. Optional so conversations written
    /// before memory support still decode.
    var id: UUID? = nil
    /// Text/code, photo and PDF attachments with everything needed to replay
    /// them. Kept after `id` so older memberwise call sites keep compiling.
    var attachments: [ChatAttachment]? = nil
    /// Files of the mini app the answer changed. Nil in older files.
    var fileChanges: [AgentFileChange]? = nil
    var metrics: AnswerMetrics? = nil
}

/// One saved chat with everything needed to reopen it.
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
    /// Kept above the date groups in the sidebar. Nil in older files.
    var isPinned: Bool? = nil
    /// Edits of an unfinished agent turn, waiting for a decision.
    var agentPending: AgentPendingEdits? = nil
    /// The last agent turn that can still be taken back.
    var agentUndo: AgentProjectUndo? = nil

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
        titleIsProvisional: Bool? = nil,
        isPinned: Bool? = nil,
        agentPending: AgentPendingEdits? = nil,
        agentUndo: AgentProjectUndo? = nil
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
        self.isPinned = isPinned
        self.agentPending = agentPending
        self.agentUndo = agentUndo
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

/// Text and files waiting in the composer of one chat.
nonisolated struct ChatDraft: Codable, Equatable, Sendable {
    var text = ""
    var attachments: [ChatAttachment] = []

    var isEmpty: Bool {
        attachments.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
