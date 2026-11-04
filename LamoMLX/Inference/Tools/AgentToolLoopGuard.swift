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
