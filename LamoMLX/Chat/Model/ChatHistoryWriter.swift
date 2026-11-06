import Foundation

/// Serializes history writes away from the main actor. Snapshots are cheap
/// value copies; JSON encoding, the backup copy and the atomic write happen
/// here. Saves inside the debounce window collapse into the latest snapshot.
actor ChatHistoryWriter {
    private let store: ChatHistoryStore
    private let delay: Duration
    private var pending: [StoredConversation]?
    private var writeTask: Task<Void, Never>?

    init(store: ChatHistoryStore, delay: Duration = .milliseconds(500)) {
        self.store = store
        self.delay = delay
    }

    func schedule(_ conversations: [StoredConversation]) {
        pending = conversations
        guard writeTask == nil else { return }

        writeTask = Task {
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            writePending()
        }
    }

    /// Writes the latest snapshot immediately. Cancelling the delayed task
    /// avoids a second write of the same or an older snapshot.
    func flush() {
        writeTask?.cancel()
        writeTask = nil
        writePending()
    }

    private func writePending() {
        guard let snapshot = pending else { return }
        pending = nil
        store.save(snapshot)
    }
}
