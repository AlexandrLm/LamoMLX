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
    /// - Parameter editing: how this window changes files. It decides which
    ///   tools the model gets.
    nonisolated func schemas(for editing: AgentEditing) -> [ToolSpec]
    nonisolated func names(for editing: AgentEditing) -> [String]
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
    /// Runs the finished project and tells what broke.
    var pageCheck: (@Sendable (MiniAppProject) async -> [AgentProblem])?
}
import Foundation

extension AgentRuntimeSession {
    /// Builds a code-mode turn around the current project. The staging copy is
    /// taken before the model starts, so a stopped turn leaves the project
    /// exactly as it was. `staged` holds the edits of such a turn when this
    /// one goes on from them.
    static func code(
        project: MiniAppProject?,
        resuming staged: AgentRunResult? = nil,
        earlierRequests: [String] = [],
        contextTokens: Int
    ) -> AgentRuntimeSession {
        let policy = AgentRunPolicy.standard
        return AgentRuntimeSession(
            profile: AgentRuntimeProfile(
                mode: .code,
                toolSet: AgentFileToolSet(),
                policy: policy,
                promptBuilder: AgentPromptBuilder(),
                pageCheck: { await AgentPageCheck.problems(in: $0) }),
            context: policy.makeContext(
                project: project,
                resuming: staged,
                contextTokens: contextTokens),
            earlierRequests: project == nil ? [] : earlierRequests)
    }
}
import Foundation

/// One prepared code-mode turn: the configuration for the engine plus the
/// mutable staging state the tools write to.
nonisolated struct AgentRuntimeSession: Sendable {
    let profile: AgentRuntimeProfile
    let context: AgentRunContext
    /// What the person asked for before and got (`AgentTranscript`).
    let earlierRequests: [String]
    /// The model's answer to `AgentRecipe.question(for:)`.
    var sampleWords: [String] = []
}
import Foundation

/// What a tool returns to the engine. The engine turns this into a
/// `ToolActivity` and into the text appended to the next model turn.
nonisolated struct AgentToolOutcome: Sendable, Equatable {
    let text: String
    let sources: [ToolSource]
    let detailSuffix: String?
    let isError: Bool
    /// The call moved the task on. Errors, repeats and stops do not, and
    /// several of them in a row end the turn.
    let isProductive: Bool
    /// Short reason for the person watching, when the call failed.
    let failure: String?

    init(
        text: String,
        sources: [ToolSource] = [],
        detailSuffix: String? = nil,
        isError: Bool = false,
        isProductive: Bool? = nil,
        failure: String? = nil
    ) {
        self.text = text
        self.sources = sources
        self.detailSuffix = detailSuffix
        self.isError = isError
        self.isProductive = isProductive ?? !isError
        self.failure = failure
    }

    static func failure(_ error: AgentRuntimeError) -> AgentToolOutcome {
        AgentToolOutcome(text: error.message, isError: true, failure: error.reason)
    }

    /// A budget stop is not a failed tool call: the model did nothing wrong,
    /// it just has to answer now.
    static func stop(_ error: AgentRuntimeError) -> AgentToolOutcome {
        AgentToolOutcome(
            text: error.message, isError: false, isProductive: false, failure: error.reason)
    }

    /// An edit that went through, with what is wrong with the file now. The
    /// model still remembers what it wrote, so this is the cheapest moment to
    /// fix a typo.
    static func edited(_ path: String, text: String, content: String) -> AgentToolOutcome {
        let problems = AgentCodeCheck.syntaxProblems(path: path, content: content)
        let warnings = problems.prefix(3).map { "\nWARNING: \($0.text)" }.joined()
        return AgentToolOutcome(
            text: text + warnings + (problems.isEmpty ? "" : "\nFix it."),
            detailSuffix: path)
    }
}
