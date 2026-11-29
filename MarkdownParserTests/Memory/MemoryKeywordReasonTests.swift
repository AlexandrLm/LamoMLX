import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct MemoryKeywordReasonTests {
    /// A downloaded but idle checkpoint is the common case: the archive must
    /// stay searchable, yet the UI has to say why the result is lexical.
    @Test func downloadedCheckpointIsNotLoaded() {
        #expect(MemoryKeywordReason.from(.downloaded) == .notLoaded)
        #expect(MemoryKeywordReason.from(.loading) == .notLoaded)
    }

    @Test func missingCheckpointIsNotDownloaded() {
        #expect(MemoryKeywordReason.from(.notDownloaded) == .notDownloaded)
        #expect(MemoryKeywordReason.from(.unavailable) == .notDownloaded)
    }

    @Test func failureAndReadyStatesAreDistinct() {
        #expect(MemoryKeywordReason.from(.failed("load")) == .loadFailed)
        #expect(MemoryKeywordReason.from(.ready) == .disabled)
    }

    @Test func reasonLabelsAreStable() {
        let reasons: [MemoryKeywordReason] = [
            .notDownloaded, .notLoaded, .loadFailed, .lowMemory, .disabled,
        ]
        #expect(Set(reasons.map(\.rawValue)).count == reasons.count)
    }
}
