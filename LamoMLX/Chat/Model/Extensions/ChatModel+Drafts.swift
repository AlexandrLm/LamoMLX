import Foundation

/// Every chat keeps what was typed and attached but not sent. The open chat's
/// draft lives in the composer properties, the others in `drafts`.
extension ChatModel {
    private var openDraftKey: String {
        currentConversationID?.uuidString ?? ChatHistoryStore.newChatDraftKey
    }

    private var openDraft: ChatDraft {
        // While a sent message is being edited, the draft is what the
        // composer held before that.
        if editingMessageID != nil, let saved = draftBeforeEditing {
            return ChatDraft(text: saved.text, attachments: saved.attachments)
        }
        return ChatDraft(text: draft, attachments: pendingAttachments)
    }

    /// Reads saved drafts and fills the composer of the fresh first chat.
    func restoreDraftsAtLaunch() {
        drafts = historyStore.loadDrafts()
        restoreDraft()
    }

    /// Puts the composer content away under the chat being left.
    func stashDraft() {
        let current = openDraft
        drafts[openDraftKey] = current.isEmpty ? nil : current
        saveOpenDraftNow()
    }

    /// Fills the composer with the draft of the chat that just opened.
    func restoreDraft() {
        let saved = drafts[openDraftKey] ?? ChatDraft()
        draft = saved.text
        pendingAttachments = saved.attachments.filter {
            variant.supportsImages || $0.images.isEmpty
        }
    }

    /// A new chat got its id with the first message: what is in the composer
    /// now belongs to that chat, not to the next new one.
    func adoptNewChatDraft() {
        forgetDraft(ChatHistoryStore.newChatDraftKey)
        draftChanged()
    }

    func forgetDraft(_ key: String) {
        drafts[key] = nil
        enqueueHistory { writer in await writer.schedule(draft: nil, key: key) }
    }

    /// Typing must not reach the disk on every character.
    func draftChanged() {
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveOpenDraftNow()
        }
    }

    func saveOpenDraftNow() {
        guard draftSaveTask != nil else { return }
        draftSaveTask?.cancel()
        draftSaveTask = nil
        let key = openDraftKey
        let current = openDraft
        enqueueHistory { writer in
            await writer.schedule(draft: current.isEmpty ? nil : current, key: key)
        }
    }
}
