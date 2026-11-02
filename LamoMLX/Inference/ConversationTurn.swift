/// A completed turn handed to the engine when recreating a session.
nonisolated struct ConversationTurn: Sendable, Equatable {
    nonisolated enum Role: Sendable {
        case user
        case assistant
    }

    let role: Role
    let text: String
}
