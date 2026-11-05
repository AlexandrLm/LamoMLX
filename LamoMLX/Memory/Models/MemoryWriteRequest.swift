import Foundation

/// A model-initiated memory change. It is always a proposal: the user confirms
/// it before the database is touched.
nonisolated enum MemoryWriteRequest: Equatable, Sendable {
    case remember(text: String)
    case forget(query: String)
}

nonisolated enum MemoryWriteOutcome: Equatable, Sendable {
    case proposalPending
    case forgetPending(count: Int)
    case notFound
    case unavailable
    case rejected(String)
}

/// Bound by `ChatModel` to the current conversation, so the engine never reads
/// or writes the memory database itself.
typealias MemoryWriteProvider =
    @Sendable (_ request: MemoryWriteRequest) async -> MemoryWriteOutcome
