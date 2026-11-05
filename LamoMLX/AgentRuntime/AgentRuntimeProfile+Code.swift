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
