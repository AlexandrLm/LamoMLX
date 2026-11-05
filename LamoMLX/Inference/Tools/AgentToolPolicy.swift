/// One source of truth for how many tool calls one answer may make.
///
/// The engine used to build this table inline and the caps drifted whenever a
/// tool was added. Keeping the limits next to the registry means a new tool
/// cannot ship without an explicit allowance, and tests can check that every
/// schema has one.
nonisolated enum AgentToolPolicy {
    /// Hard ceiling for all tools together. Ten calls is generous for a small
    /// model and still bounds the time one answer can spend on tools.
    static let totalCalls = 10

    /// Per-tool caps. A repeated identical call is answered from the loop
    /// guard and does not consume the per-tool allowance again, but every call
    /// still counts against `totalCalls`.
    static let perTool: [AgentToolName: Int] = [
        .webSearch: 4,
        .openLink: 4,
        .weather: 2,
        .searchMemory: 2,
    ]

    static var perToolNames: [String: Int] {
        perTool.reduce(into: [:]) { result, entry in
            result[entry.key.rawValue] = entry.value
        }
    }

    static func makeBudget() -> AgentToolBudget {
        AgentToolBudget(total: totalCalls, perTool: perToolNames)
    }
}
