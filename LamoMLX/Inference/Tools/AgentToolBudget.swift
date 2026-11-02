/// Caps how many tool calls one answer can make, so a small model cannot get
/// stuck in a tool-call loop.
actor AgentToolBudget {
    private var remaining: Int

    init(limit: Int) {
        remaining = max(0, limit)
    }

    func consume() -> Bool {
        guard remaining > 0 else { return false }
        remaining -= 1
        return true
    }
}
