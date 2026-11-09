import Foundation
import os

extension MemoryController {
    // MARK: - Helpers

    /// Runs fire-and-forget indexing that `clearAll` can stop. Untracked tasks
    /// used to outlive a wipe and write deleted rows back into the database.
    func runBackground(_ operation: @escaping @MainActor () async -> Void) {
        guard !isClearing else { return }
        let id = UUID()
        backgroundTasks[id] = Task { @MainActor [weak self] in
            await operation()
            self?.backgroundTasks[id] = nil
        }
    }

    func stopBackgroundWork() async {
        let tasks = Array(backgroundTasks.values)
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
        backgroundTasks.removeAll()
        statsRefreshTask?.cancel()
        statsRefreshTask = nil
        jobTask?.cancel()
        jobTask = nil
    }

    /// Coalesces refresh bursts: one turn used to run nine COUNT queries, so a
    /// fast conversation serialized dozens of identical stats reads.
    func scheduleStatsRefresh() {
        statsRefreshTask?.cancel()
        statsRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, let self else { return }
            await self.refreshStats()
        }
    }

    /// Stops an extraction that belongs to the chat being deleted before the
    /// database rows are removed. Cancellation is cooperative; awaiting the
    /// job guarantees it cannot write after the caller wipes its sources.
    func cancelActiveExtraction(for conversationID: UUID) async {
        deletedConversations.insert(conversationID)
        extractionScheduler.reset(conversationID: conversationID)
        guard activeExtractionConversationID == conversationID,
            let task = jobTask
        else { return }
        task.cancel()
        await task.value
        self.jobTask = nil
    }

    func isCurrent(_ expected: Int) -> Bool {
        expected == generation && !isClearing && !Task.isCancelled
    }

    func log(_ error: Error) {
        AppLog.memory.error("\(error, privacy: .public)")
    }
}
