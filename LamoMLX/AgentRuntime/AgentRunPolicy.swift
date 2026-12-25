import Foundation

/// Hard caps for one agent turn. Enough to build a small project from nothing,
/// and still finite: a small model loops, and nobody is there to stop it.
nonisolated struct AgentRunPolicy: Sendable, Equatable {
    static let standard = AgentRunPolicy()

    let maxToolCalls: Int
    let perTool: [AgentFileToolName: Int]
    let defaultReadLines: Int
    let maxReadLines: Int
    let maxReadCharacters: Int
    let maxPatchCharacters: Int
    let minOutputCharacters: Int
    let maxOutputCharacters: Int
    /// Counted from the first tool call: loading and prefill are not the
    /// model's fault. A file the model has just written is never refused for
    /// being late.
    let timeLimit: Duration
    /// Refused calls in one turn before it is ended without asking the model.
    let maxRefusedCalls: Int
    /// Calls in a row that changed and showed nothing, before the model gets
    /// a fresh window, and the same number again before the turn ends.
    let maxIdleCalls: Int
    /// Unreadable tool calls the model may repeat.
    let maxRecoveries: Int
    /// Fresh starts after the context window filled up with file contents.
    let maxWindows: Int
    /// Rounds spent on problems `AgentCodeCheck` found in the finished work.
    let maxFixRounds: Int

    init(
        maxToolCalls: Int = 28,
        perTool: [AgentFileToolName: Int] = [
            .listFiles: 3,
            .readFile: 10,
            .searchFiles: 4,
            .writeFile: 8,
            .patchFile: 12,
            .deleteFile: 4,
        ],
        defaultReadLines: Int = 80,
        maxReadLines: Int = 160,
        maxReadCharacters: Int = 8_000,
        maxPatchCharacters: Int = 16_000,
        minOutputCharacters: Int = 8_000,
        maxOutputCharacters: Int = 24_000,
        timeLimit: Duration = .seconds(900),
        maxRefusedCalls: Int = 2,
        maxIdleCalls: Int = 3,
        maxRecoveries: Int = 3,
        maxWindows: Int = 4,
        maxFixRounds: Int = 2
    ) {
        self.maxToolCalls = maxToolCalls
        self.perTool = perTool
        self.defaultReadLines = defaultReadLines
        self.maxReadLines = maxReadLines
        self.maxReadCharacters = maxReadCharacters
        self.maxPatchCharacters = maxPatchCharacters
        self.minOutputCharacters = minOutputCharacters
        self.maxOutputCharacters = maxOutputCharacters
        self.timeLimit = timeLimit
        self.maxRefusedCalls = maxRefusedCalls
        self.maxIdleCalls = maxIdleCalls
        self.maxRecoveries = maxRecoveries
        self.maxWindows = maxWindows
        self.maxFixRounds = maxFixRounds
    }

    /// `max(8_000, min(24_000, contextTokens * 3 / 2))`.
    func outputLimit(contextTokens: Int) -> Int {
        let tokens = max(0, contextTokens)
        let scaled = tokens * 3 / 2
        return max(minOutputCharacters, min(maxOutputCharacters, scaled))
    }

    func makeContext(
        project: MiniAppProject?,
        resuming staged: AgentRunResult? = nil,
        contextTokens: Int,
        startedAt: ContinuousClock.Instant? = nil
    ) -> AgentRunContext {
        AgentRunContext(
            project: project,
            resuming: staged,
            policy: self,
            contextTokens: contextTokens,
            startedAt: startedAt)
    }
}
