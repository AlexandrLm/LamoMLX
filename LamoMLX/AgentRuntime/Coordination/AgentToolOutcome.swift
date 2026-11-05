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
