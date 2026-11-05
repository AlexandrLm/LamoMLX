import Foundation

/// Hard caps for one agent turn. They are intentionally lower than what the
/// model would like: a small model loops, and context on an iPhone is scarce.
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
    let timeLimit: Duration

    init(
        maxToolCalls: Int = 16,
        perTool: [AgentFileToolName: Int] = [
            .listFiles: 3,
            .readFile: 8,
            .searchFiles: 3,
            .writeFile: 4,
            .patchFile: 6,
        ],
        defaultReadLines: Int = 80,
        maxReadLines: Int = 160,
        maxReadCharacters: Int = 8_000,
        maxPatchCharacters: Int = 16_000,
        minOutputCharacters: Int = 8_000,
        maxOutputCharacters: Int = 24_000,
        timeLimit: Duration = .seconds(180)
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
    }

    /// `max(8_000, min(24_000, contextTokens * 3 / 2))`.
    func outputLimit(contextTokens: Int) -> Int {
        let tokens = max(0, contextTokens)
        let scaled = tokens * 3 / 2
        return max(minOutputCharacters, min(maxOutputCharacters, scaled))
    }

    func makeContext(
        project: MiniAppProject?,
        contextTokens: Int,
        startedAt: ContinuousClock.Instant = ContinuousClock().now
    ) -> AgentRunContext {
        AgentRunContext(
            project: project,
            policy: self,
            contextTokens: contextTokens,
            startedAt: startedAt)
    }
}
