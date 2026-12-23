import Foundation
import os

/// Serializes history writes away from the main actor. Changes inside the
/// debounce window collapse into the latest state of each chat and draft.
actor ChatHistoryWriter {
    private let store: ChatHistoryStore
    private let delay: Duration
    private var chats: [UUID: StoredConversation?] = [:]
    private var drafts: [String: ChatDraft?] = [:]
    private var writeTask: Task<Void, Never>?
    private var onFailure: (@Sendable (String) -> Void)?

    init(store: ChatHistoryStore, delay: Duration = .milliseconds(500)) {
        self.store = store
        self.delay = delay
    }

    /// Called when a write fails; the changes stay queued for the next one.
    func setFailureHandler(_ handler: @escaping @Sendable (String) -> Void) {
        onFailure = handler
    }

    /// `nil` deletes the chat.
    func schedule(_ id: UUID, _ conversation: StoredConversation?) {
        chats[id] = .some(conversation)
        writeLater()
    }

    func schedule(draft: ChatDraft?, key: String) {
        drafts[key] = .some(draft)
        writeLater()
    }

    /// Writes the latest changes immediately. Cancelling the delayed task
    /// avoids a second write of the same or an older state.
    func flush() {
        writeTask?.cancel()
        writeTask = nil
        writePending()
    }

    private func writeLater() {
        guard writeTask == nil else { return }
        writeTask = Task {
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            writeTask = nil
            writePending()
        }
    }

    private func writePending() {
        guard !chats.isEmpty || !drafts.isEmpty else { return }
        var changes: [ChatHistoryStore.Change] = chats.map { id, chat in
            chat.map { .upsert($0) } ?? .delete(id)
        }
        // After the chats: deleting a chat also deletes its draft.
        changes += drafts.map { .draft(key: $0.key, $0.value) }
        do {
            try store.apply(changes)
            chats = [:]
            drafts = [:]
        } catch {
            AppLog.history.error("Saving chats failed: \(error, privacy: .public)")
            onFailure?(error.localizedDescription)
        }
    }
}
