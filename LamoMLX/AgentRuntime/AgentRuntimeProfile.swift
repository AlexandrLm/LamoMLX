import Foundation
import MLXLMCommon

/// A tool set owns its schemas and its dispatcher. It has no MLX state and no
/// engine reference: the engine only calls `execute`.
nonisolated protocol AgentToolSet: Sendable {
    nonisolated var schemas: [ToolSpec] { get }
    nonisolated func execute(
        _ call: ToolCall,
        context: AgentRunContext
    ) async -> AgentToolOutcome
}

/// Immutable description of one mode. The profile never owns weights; it only
/// tells the engine which tools and prompt to use for this turn.
nonisolated struct AgentRuntimeProfile: Sendable {
    let mode: AgentMode
    let toolSet: any AgentToolSet
    let policy: AgentRunPolicy
    let promptBuilder: AgentPromptBuilder
}
