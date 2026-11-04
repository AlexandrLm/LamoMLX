import Foundation

extension ChatModel {
    /// Starts an empty chat. The current transcript is already persisted after
    /// every turn; this also handles the case where generation is still running.
    func startNewChat() async {
        guard !isBusy else { return }

        isLoadingConversation = true
        defer { isLoadingConversation = false }

        if isGenerating {
            stop()
            await generationTask?.value
        }

        persistConversation()
        currentConversationID = nil
        messages.removeAll()
        expandedReasoningIDs.removeAll()
        lastTurnEnergy = nil
        pendingPrompt = nil
        pendingPromptImages = []
        pendingImages = []
        draft = ""
        await engine.clear()
    }

    /// Replaces the visible transcript with a saved one and rebuilds the live
    /// session context so the model continues that conversation, not the old one.
    func openConversation(_ id: UUID) async {
        guard !isBusy, id != currentConversationID else { return }

        isLoadingConversation = true
        defer { isLoadingConversation = false }

        if isGenerating {
            stop()
            await generationTask?.value
        }

        persistConversation()

        guard let stored = conversations.first(where: { $0.id == id }) else { return }

        currentConversationID = id
        messages = stored.messages.map { message in
            ChatMessage(
                role: message.role == "user" ? .user : .assistant,
                text: message.text,
                reasoning: message.reasoning,
                images: (message.images ?? []).map { ChatImage(data: $0) }
            )
        }
        expandedReasoningIDs.removeAll()
        lastTurnEnergy = nil
        pendingPrompt = nil
        pendingPromptImages = []
        pendingImages = []
        draft = ""

        guard isReady else { return }
        do {
            try await engine.apply(
                settings: settings,
                history: Self.conversationTurns(from: messages)
            )
        } catch {
            // The transcript stays usable; the next load or settings change
            // rebuilds the session from the same messages.
            #if DEBUG
                print("HISTORY: failed to restore session context: \(error)")
            #endif
        }
    }

    /// Deletes the chat from history. Deleting the open chat leaves the user on
    /// a fresh empty one.
    func deleteConversation(_ id: UUID) async {
        guard !isBusy else { return }

        if id == currentConversationID {
            isLoadingConversation = true
            defer { isLoadingConversation = false }

            if isGenerating {
                stop()
                await generationTask?.value
            }

            currentConversationID = nil
            messages.removeAll()
            expandedReasoningIDs.removeAll()
            lastTurnEnergy = nil
            pendingPrompt = nil
            pendingPromptImages = []
            pendingImages = []
            draft = ""
            await engine.clear()
        }

        conversations.removeAll { $0.id == id }
        historyStore.save(conversations)
    }

    /// Writes the current transcript into its history entry. Called after the
    /// user's turn and after every finished answer, so a chat appears in the
    /// list immediately.
    func persistConversation() {
        let stored = messages.compactMap { message -> StoredChatMessage? in
            guard !message.isStreaming, !message.text.isEmpty || !message.images.isEmpty
            else { return nil }
            return StoredChatMessage(
                role: message.role == .user ? "user" : "assistant",
                text: message.text,
                reasoning: message.reasoning,
                images: message.images.isEmpty ? nil : message.images.map(\.data)
            )
        }
        guard !stored.isEmpty else { return }

        let now = Date()

        if let id = currentConversationID,
            let index = conversations.firstIndex(where: { $0.id == id })
        {
            conversations[index].messages = stored
            conversations[index].updatedAt = now
        } else {
            let id = UUID()
            currentConversationID = id
            let firstUser = messages.first(where: { $0.role == .user })
            let prompt = firstUser?.text ?? ""
            let title =
                prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !(firstUser?.images.isEmpty ?? true)
                ? "Изображение"
                : StoredConversation.makeTitle(from: prompt)
            conversations.append(
                StoredConversation(
                    id: id,
                    title: title,
                    createdAt: now,
                    updatedAt: now,
                    messages: stored
                )
            )
        }

        conversations.sort { $0.updatedAt > $1.updatedAt }
        historyStore.save(conversations)
    }
}
