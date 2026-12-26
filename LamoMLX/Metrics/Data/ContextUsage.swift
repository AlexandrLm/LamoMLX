import Foundation

/// What fills the model's window, layer by layer. The strip above the input,
/// the model picker and the metrics screen all read this one value.
nonisolated struct ContextUsage: Equatable, Sendable {
    enum Layer: CaseIterable, Sendable {
        /// The system message with the summary of what no longer fits.
        case instructions
        /// Descriptions of the tools and what they returned.
        case tools
        /// Files of the mini app the agent works on.
        case files
        case questions
        case answers
    }

    private var tokens: [Layer: Int] = [:]
    var limit = 1
    /// The engine counted the total; otherwise all of it is an estimate.
    var isMeasured = false
    /// Questions the model still reads word for word.
    var turns = 0

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    subscript(layer: Layer) -> Int {
        get { tokens[layer] ?? 0 }
        set { tokens[layer] = max(0, newValue) }
    }

    var used: Int { tokens.values.reduce(0, +) }
    var free: Int { max(0, limit - used) }
    var fraction: Double { min(1, Double(used) / Double(limit)) }

    func share(of layer: Layer) -> Double {
        // An overfull window still draws as one full row.
        Double(self[layer]) / Double(max(limit, used))
    }

    /// About how many more questions fit before the chat starts to retell its
    /// beginning. Nil without a finished turn to judge by.
    var answersLeft: Int? {
        guard turns > 0 else { return nil }
        let perTurn = Double(self[.questions] + self[.answers]) / Double(turns)
        guard perTurn >= 1 else { return nil }
        let room = Double(limit) * ChatContextPlanner.compactionThreshold - Double(used)
        return max(0, Int(room / perTurn))
    }

    /// The same layers with every estimate multiplied.
    func scaled(by factor: Double) -> ContextUsage {
        var copy = self
        for layer in Layer.allCases {
            copy[layer] = Int((Double(self[layer]) * factor).rounded())
        }
        return copy
    }

    /// Fits the layers to what the engine counted. What the tools returned is
    /// in the window and not in the transcript, so with `usedTools` a surplus
    /// is theirs.
    func fitted(to measured: Int, usedTools: Bool) -> ContextUsage {
        guard measured > 0, used > 0 else { return self }
        var copy = self
        if !usedTools || measured < used {
            copy = scaled(by: Double(measured) / Double(used))
        }
        let rest = measured - copy.used
        if rest != 0 {
            let target =
                usedTools && rest > 0
                ? .tools : Layer.allCases.max { copy[$0] < copy[$1] } ?? .answers
            copy[target] += rest
        }
        copy.isMeasured = true
        return copy
    }
}
