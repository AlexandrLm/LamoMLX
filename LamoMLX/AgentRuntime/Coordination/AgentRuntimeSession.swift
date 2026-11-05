import Foundation

/// One prepared code-mode turn: the configuration for the engine plus the
/// mutable staging state the tools write to.
nonisolated struct AgentRuntimeSession: Sendable {
    let profile: AgentRuntimeProfile
    let context: AgentRunContext
}
