import Foundation

/// Why the last search stayed lexical. A keyword-only result is not a failure,
/// but silently looking like a hybrid search is: the settings screen shows the
/// reason and the counters record it.
nonisolated enum MemoryKeywordReason: String, Sendable, Equatable {
    case notDownloaded
    case notLoaded
    case loadFailed
    case lowMemory
    case disabled

    static func from(
        _ state: MemoryController.EmbeddingState
    ) -> MemoryKeywordReason {
        switch state {
        case .downloaded, .loading: .notLoaded
        case .lowMemory: .lowMemory
        case .failed: .loadFailed
        case .unavailable, .notDownloaded: .notDownloaded
        case .ready: .disabled
        }
    }
}
