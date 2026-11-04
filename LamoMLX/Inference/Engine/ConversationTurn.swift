import Foundation

/// A completed turn handed to the engine when recreating a session.
nonisolated struct ConversationTurn: Sendable, Equatable {
    nonisolated enum Role: Sendable {
        case user
        case assistant
    }

    let role: Role
    let text: String
    /// JPEG-encoded images attached to a user turn, in message order.
    let images: [Data]
    /// Pages used by the assistant turn. Replayed as a compact note so a
    /// follow-up can refer to the same sources without searching again.
    let sources: [ToolSource]

    init(
        role: Role,
        text: String,
        images: [Data] = [],
        sources: [ToolSource] = []
    ) {
        self.role = role
        self.text = text
        self.images = images
        self.sources = sources
    }
}
