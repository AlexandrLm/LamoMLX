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

    init(role: Role, text: String, images: [Data] = []) {
        self.role = role
        self.text = text
        self.images = images
    }
}
