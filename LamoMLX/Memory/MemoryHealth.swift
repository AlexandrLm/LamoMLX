import Foundation

/// Observable health summary for the memory settings screen. It is a snapshot:
/// callers refresh it instead of observing database internals.
nonisolated struct MemoryHealth: Equatable, Sendable {
    var storeAvailable: Bool
    var embeddingMode: MemoryEmbeddingMode
    var staleVectors: Int
    var pendingJobs: Int
    var failedJobs: Int
    var lastSearch: MemorySearchDiagnostics?

    static let unavailable = MemoryHealth(
        storeAvailable: false,
        embeddingMode: .unavailable,
        staleVectors: 0,
        pendingJobs: 0,
        failedJobs: 0,
        lastSearch: nil)
}
