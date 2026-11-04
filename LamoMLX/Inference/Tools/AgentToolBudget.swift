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
