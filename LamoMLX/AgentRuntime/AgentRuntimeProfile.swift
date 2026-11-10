import Foundation

/// The chat has exactly two runtimes. The mode is sticky per conversation:
/// one answer never flips it back on its own.
nonisolated enum AgentMode: String, Codable, CaseIterable, Sendable {
    case chat
    case code
}
import Foundation

/// Feature flag for the code runtime. Stage 4 enables it by default; users can
/// still turn it off in UserDefaults. The explicit mini-app bar switch and a
/// saved per-chat mode keep chat-style answers available.
nonisolated enum AgentRuntimeSettings {
    static let defaultsKey = "agentRuntime.v1"

    static var isEnabled: Bool {
        isEnabled(in: .standard)
    }

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        (defaults.object(forKey: defaultsKey) as? Bool) ?? true
    }

    static func setEnabled(
        _ enabled: Bool,
        in defaults: UserDefaults = .standard
    ) {
        defaults.set(enabled, forKey: defaultsKey)
    }
}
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
import Foundation

extension AgentRuntimeSession {
    /// Builds a code-mode turn around the current project. The staging copy is
    /// taken before the model starts, so a stopped turn leaves the project
    /// exactly as it was.
    static func code(
        project: MiniAppProject?,
        contextTokens: Int
    ) -> AgentRuntimeSession {
        let policy = AgentRunPolicy.standard
        return AgentRuntimeSession(
            profile: AgentRuntimeProfile(
                mode: .code,
                toolSet: AgentFileToolSet(),
                policy: policy,
                promptBuilder: AgentPromptBuilder()),
            context: policy.makeContext(
                project: project,
                contextTokens: contextTokens))
    }
}
import Foundation

/// One prepared code-mode turn: the configuration for the engine plus the
/// mutable staging state the tools write to.
nonisolated struct AgentRuntimeSession: Sendable {
    let profile: AgentRuntimeProfile
    let context: AgentRunContext
}
import Foundation

/// What a tool returns to the engine. The engine turns this into a
/// `ToolActivity` and into the text appended to the next model turn.
nonisolated struct AgentToolOutcome: Sendable, Equatable {
    let text: String
    let sources: [ToolSource]
    let detailSuffix: String?
    let isError: Bool

    init(
        text: String,
        sources: [ToolSource] = [],
        detailSuffix: String? = nil,
        isError: Bool = false
    ) {
        self.text = text
        self.sources = sources
        self.detailSuffix = detailSuffix
        self.isError = isError
    }

    static func failure(_ error: AgentRuntimeError) -> AgentToolOutcome {
        AgentToolOutcome(text: error.message, isError: true)
    }

    /// A budget stop is not a failed tool call: the model did nothing wrong,
    /// it just has to answer now.
    static func stop(_ error: AgentRuntimeError) -> AgentToolOutcome {
        AgentToolOutcome(text: error.message, isError: false)
    }
}
