import Foundation

/// Notices a model that writes the same words again and again. Code turns run
/// without a penalty for repetition, because code repeats itself; nothing else
/// would stop such an answer before the limit of tokens.
nonisolated struct AgentLoopGuard {
    private static let longestUnit = 200
    private static let repeats = 6
    private static let minimumLength = 240

    private var tail: [UInt8] = []
    private var unchecked = 0

    /// Whether the text ends with one piece of it repeated many times over.
    mutating func isLooping(after chunk: String) -> Bool {
        tail += chunk.utf8
        unchecked += chunk.utf8.count
        guard unchecked >= 64 else { return false }
        unchecked = 0
        tail = tail.suffix(Self.longestUnit * Self.repeats)
        return (1...Self.longestUnit).contains { unit in
            let length = max(unit * Self.repeats, Self.minimumLength)
            guard tail.count >= length else { return false }
            return (1...(length - unit)).allSatisfy {
                tail[tail.count - $0] == tail[tail.count - $0 - unit]
            }
        }
    }
}
