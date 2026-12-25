import Foundation

/// One message in the conversation shown by the UI.
nonisolated struct ChatMessage: Identifiable, Equatable, Sendable {
    nonisolated enum Role: Sendable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    var text: String
    /// Private reasoning the model produced before its answer, if any.
    var reasoning: String
    /// Failure that ended this turn early. It is shown as a separate notice and
    /// never becomes part of `text`, so it is neither saved to history nor
    /// replayed to the model as if the assistant had written it.
    var errorMessage: String?
    var isStreaming: Bool
    /// The model ran out of its token budget while still reasoning, so the
    /// answer never started. The UI offers a retry instead of an empty bubble.
    var endedWithoutAnswer: Bool
    /// Generation speed reported by the engine at the end of the turn.
    var tokensPerSecond: Double?
    /// Why the engine stopped, when it reported a reason. `.length` marks an
    /// answer that hit the token budget even if it already contains text.
    var stopReason: InferenceInfo.StopReason?
    /// Tokens generated in this turn, when the engine reported them.
    var generatedTokens: Int?
    /// Tokens per pass of the chat model when a drafter helped.
    var draftTokensPerPass: Double?
    /// Tool calls made while producing this answer.
    var toolActivities: [ToolActivity]
    /// Files of the mini app this answer changed, once the change is applied.
    var fileChanges: [AgentFileChange]
    /// Files attached to a user message, in the order they were added.
    var attachments: [ChatAttachment]
    /// Cached lengths keep the metrics screen from rescanning every message
    /// while an answer streams.
    private(set) var textCharacterCount: Int
    private(set) var textUTF8Count: Int

    /// Images the vision encoder receives, including rendered PDF pages.
    var visionImages: [ChatImage] {
        attachments.flatMap(\.images)
    }

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        reasoning: String = "",
        errorMessage: String? = nil,
        isStreaming: Bool = false,
        endedWithoutAnswer: Bool = false,
        tokensPerSecond: Double? = nil,
        stopReason: InferenceInfo.StopReason? = nil,
        generatedTokens: Int? = nil,
        draftTokensPerPass: Double? = nil,
        toolActivities: [ToolActivity] = [],
        fileChanges: [AgentFileChange] = [],
        attachments: [ChatAttachment] = []
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.textCharacterCount = text.count
        self.textUTF8Count = text.utf8.count
        self.reasoning = reasoning
        self.errorMessage = errorMessage
        self.isStreaming = isStreaming
        self.endedWithoutAnswer = endedWithoutAnswer
        self.tokensPerSecond = tokensPerSecond
        self.stopReason = stopReason
        self.generatedTokens = generatedTokens
        self.draftTokensPerPass = draftTokensPerPass
        self.toolActivities = toolActivities
        self.fileChanges = fileChanges
        self.attachments = attachments
    }

    mutating func appendText(_ chunk: String) {
        text += chunk
        textCharacterCount += chunk.count
        textUTF8Count += chunk.utf8.count
    }

    mutating func clearText() {
        text = ""
        textCharacterCount = 0
        textUTF8Count = 0
    }
}
