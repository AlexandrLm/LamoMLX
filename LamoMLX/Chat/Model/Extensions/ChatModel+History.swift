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
        await flushHistory()

        // A prompt queued for a checkpoint that never loaded must survive the
        // reset: put it and its attachments back into the composer instead of
        // silently dropping what the user typed.
        restorePendingPromptToDraft(supportsImages: variant.supportsImages)
        dismissAttachmentNotice()

        currentConversationID = nil
        messages.removeAll()
        miniAppProject = nil
        agentMode = .chat
        agentRunNotice = nil
        agentLastChanges = []
        agentLiveProject = nil
        agentUndo = nil
        expandedReasoningIDs.removeAll()
        lastTurnEnergy = nil
        resetContextState()
        cancelEditing()

        // A fresh chat must not inherit the previous download failure screen.
        if case .failed = phase {
            phase = .idle
            offersDownloadResume = false
        }

        await engine.clear()
        sessionDirty = false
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

        guard let stored = conversations.first(where: { $0.id == id }) else { return }

        let restored = stored.messages.map { message in
            ChatMessage(
                id: message.id ?? UUID(),
                role: message.role == "user" ? .user : .assistant,
                text: message.text,
                reasoning: message.reasoning,
                endedWithoutAnswer: message.endedWithoutAnswer ?? false,
                stopReason: message.stopReason.flatMap {
                    InferenceInfo.StopReason(rawValue: $0)
                },
                generatedTokens: message.generatedTokens,
                toolActivities: message.toolActivities ?? [],
                attachments: message.attachments
                    ?? (message.images ?? []).map {
                        ChatAttachment.image(ChatImage(data: $0))
                    }
            )
        }

        // Rebuild the live session before swapping the screen. If the rebuild
        // fails, the user keeps the previous, still-consistent conversation
        // instead of sending the next prompt into another chat's context.
        if isReady {
            do {
                try await engine.apply(
                    settings: Self.sessionSettings(settings, summary: stored.contextSummary),
                    history: Self.conversationTurns(
                        from: Self.visibleToModel(restored, from: stored.contextStartID))
                )
            } catch {
                sessionErrorMessage = error.localizedDescription
                return
            }
        }

        persistConversation()
        await flushHistory()

        currentConversationID = id
        messages = restored
        miniAppProject = stored.miniApp
        agentMode = stored.agentMode.flatMap(AgentMode.init(rawValue:)) ?? .chat
        agentRunNotice = nil
        agentLastChanges = []
        agentLiveProject = nil
        agentUndo = nil
        sessionDirty = false
        expandedReasoningIDs.removeAll()
        lastTurnEnergy = nil
        editingMessageID = nil
        draftBeforeEditing = nil
        let boundary = stored.contextStartID.flatMap { id in
            restored.contains { $0.id == id } ? id : nil
        }
        resetContextState(
            summary: boundary == nil ? nil : stored.contextSummary, startID: boundary)
        pendingPrompt = nil
        pendingPromptAttachments = []
        pendingAttachments = []
        dismissAttachmentNotice()
        draft = ""
    }

    /// Changes the sticky runtime mode from the mini-app bar. Only an idle
    /// chat may switch; the choice is saved with the current conversation and
    /// the first message of a new chat picks it up through
    /// `persistConversation`.
    func setAgentMode(_ mode: AgentMode) {
        guard !isGenerating, !isBusy, agentMode != mode else { return }
        agentMode = mode
        agentRunNotice = nil
        agentLastChanges = []
        persistConversation()
    }

    /// Keeps both the draft and a queued prompt when the composer already has
    /// text: losing either one is worse than sending them as one message.
    static func mergeDraft(_ draft: String, with prompt: String) -> String {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return prompt
        }
        return draft + "\n\n" + prompt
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
            miniAppProject = nil
            agentMode = .chat
            agentRunNotice = nil
            agentLastChanges = []
            agentLiveProject = nil
            agentUndo = nil
            expandedReasoningIDs.removeAll()
            lastTurnEnergy = nil
            resetContextState()
            editingMessageID = nil
            draftBeforeEditing = nil
            pendingPrompt = nil
            pendingPromptAttachments = []
            pendingAttachments = []
            dismissAttachmentNotice()
            draft = ""
            await engine.clear()
        }

        conversations.removeAll { $0.id == id }
        conversationSearchIndex[id] = nil
        scheduleHistoryWrite()
        await flushHistory()
    }

    private static func titleName(for attachment: ChatAttachment) -> String {
        attachment.kind == .image
            ? String(localized: "Изображение")
            : attachment.name
    }

    /// Writes the current transcript into its history entry. Called after the
    /// user's turn and after every finished answer, so a chat appears in the
    /// list immediately.
    func persistConversation() {
        let stored = messages.compactMap { message -> StoredChatMessage? in
            guard !message.isStreaming else { return nil }
            let attachments = message.attachments
            let hasContent = !message.text.isEmpty || !attachments.isEmpty
                || !message.reasoning.isEmpty || !message.toolActivities.isEmpty
            guard hasContent else { return nil }
            return StoredChatMessage(
                role: message.role == .user ? "user" : "assistant",
                text: message.text,
                reasoning: message.reasoning,
                toolActivities: message.toolActivities.isEmpty ? nil : message.toolActivities,
                endedWithoutAnswer: message.endedWithoutAnswer ? true : nil,
                stopReason: message.stopReason?.rawValue,
                generatedTokens: message.generatedTokens,
                id: message.id,
                attachments: attachments.isEmpty ? nil : attachments
            )
        }
        guard !stored.isEmpty else { return }

        let now = Date()

        if let id = currentConversationID,
            let index = conversations.firstIndex(where: { $0.id == id })
        {
            // Re-saving an unchanged transcript must not bump `updatedAt`:
            // opening another chat or starting a new one would otherwise move
            // the current chat to the top of the sidebar.
            guard conversations[index].messages != stored
                || conversations[index].miniApp != miniAppProject
                || conversations[index].agentMode != agentMode.rawValue
                || conversations[index].contextSummary != contextSummary
                || conversations[index].contextStartID != contextStartID
            else { return }
            conversations[index].messages = stored
            conversations[index].miniApp = miniAppProject
            conversations[index].agentMode = agentMode.rawValue
            conversations[index].contextSummary = contextSummary
            conversations[index].contextStartID = contextStartID
            conversations[index].updatedAt = now
            conversationSearchIndex[id] = Self.searchText(
                title: conversations[index].title, messages: stored)
        } else {
            let id = UUID()
            currentConversationID = id
            let firstUser = messages.first(where: { $0.role == .user })
            let prompt = firstUser?.text ?? ""
            let titleSource =
                prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? firstUser?.attachments.first.map(Self.titleName(for:)) ?? ""
                : prompt
            let title = StoredConversation.makeTitle(from: titleSource)
            conversations.append(
                StoredConversation(
                    id: id,
                    title: title,
                    createdAt: now,
                    updatedAt: now,
                    messages: stored,
                    miniApp: miniAppProject,
                    agentMode: agentMode.rawValue,
                    contextSummary: contextSummary,
                    contextStartID: contextStartID,
                    titleIsProvisional: true
                )
            )
            conversationSearchIndex[id] = Self.searchText(
                title: title, messages: stored)
        }

        conversations.sort { $0.updatedAt > $1.updatedAt }
        scheduleHistoryWrite()
    }

    /// IDs whose cached title or message text contains `needle`. The index is
    /// lowercased once, not per keystroke; previews and old chats included.
    func conversationIDs(matching needle: String) -> Set<UUID> {
        let query = needle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return Set(conversations.map(\.id)) }
        return Set(
            conversationSearchIndex.compactMap { id, text in
                text.contains(query) ? id : nil
            })
    }

    /// Rebuilds the cache after loading history from disk.
    func rebuildConversationSearchIndex() {
        var index: [UUID: String] = [:]
        index.reserveCapacity(conversations.count)
        for conversation in conversations {
            // A duplicated id in a hand-edited file must not crash startup.
            index[conversation.id] = Self.searchText(
                title: conversation.title, messages: conversation.messages)
        }
        conversationSearchIndex = index
    }

    static func searchText(
        title: String, messages: [StoredChatMessage]
    ) -> String {
        (title + "\n" + messages.map(\.text).joined(separator: "\n")).lowercased()
    }

    /// Queues the latest snapshot behind any earlier hand-off. The write itself
    /// runs in `ChatHistoryWriter`, not on the main actor.
    func scheduleHistoryWrite() {
        let snapshot = conversations
        let previous = historyEnqueueTask
        let writer = historyWriter
        historyEnqueueTask = Task {
            await previous?.value
            await writer.schedule(snapshot)
        }
    }

    /// Waits for the queued snapshot and writes it now. Generation completion,
    /// chat switches and backgrounding use this so no recent turn is lost.
    func flushHistory() async {
        if let task = historyEnqueueTask {
            await task.value
        }
        await historyWriter.flush()
    }
}
