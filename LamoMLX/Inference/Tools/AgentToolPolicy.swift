import Foundation

/// Names shared by the tool schemas, the dispatcher and the UI.
nonisolated enum AgentToolName: String, CaseIterable, Sendable {
    case webSearch = "web_search"
    case openLink = "open_link"
    case weather = "get_weather"
    case searchMemory = "search_memory"
}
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
/// Caps how many tool calls one answer can make, so a small model cannot get
/// stuck in a tool-call loop. Individual tools get their own smaller caps:
/// repeating a web search four times is rarely useful and is more likely to
/// get the search endpoint rate-limiting the app.
actor AgentToolBudget {
    private var totalRemaining: Int
    private var perToolRemaining: [String: Int]

    init(total: Int, perTool: [String: Int] = [:]) {
        totalRemaining = max(0, total)
        perToolRemaining = perTool.mapValues { max(0, $0) }
    }

    /// A repeated identical call is already answered from the loop guard's
    /// cache; it counts against the total budget so the loop still terminates,
    /// but not against the per-tool cap it may have exhausted already.
    func consume(_ name: String, repeated: Bool = false) -> Bool {
        guard totalRemaining > 0 else { return false }
        if !repeated, let remaining = perToolRemaining[name] {
            guard remaining > 0 else { return false }
            perToolRemaining[name] = remaining - 1
        }
        totalRemaining -= 1
        return true
    }
}
import Foundation

/// Per-answer memory of tool calls. A small model often repeats the same search
/// or reopens the same broken link; returning the first outcome from this cache
/// avoids another network request and lets the caller tell the model to move on.
actor AgentToolLoopGuard {
    struct CachedCall: Sendable {
        let result: AgentTools.ToolExecutionResult?
        let error: String?
        var repeats: Int
    }

    private var entries: [String: CachedCall] = [:]

    func cached(for signature: String) -> CachedCall? {
        entries[signature]
    }

    func noteRepeat(for signature: String) -> Int {
        guard var entry = entries[signature] else { return 0 }
        entry.repeats += 1
        entries[signature] = entry
        return entry.repeats
    }

    func record(_ signature: String, result: AgentTools.ToolExecutionResult) {
        guard entries[signature] == nil else { return }
        entries[signature] = CachedCall(result: result, error: nil, repeats: 0)
    }

    func recordFailure(_ signature: String, error: String) {
        guard entries[signature] == nil else { return }
        entries[signature] = CachedCall(result: nil, error: error, repeats: 0)
    }
}
