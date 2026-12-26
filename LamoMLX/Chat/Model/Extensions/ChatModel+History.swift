import Foundation

extension ChatModel {
    /// Everything that belongs to one open chat. Starting, opening and
    /// deleting a chat all go through `show(_:)`, so a new per-chat property
    /// has one place to be reset.
    struct OpenChat {
        var id: UUID?
        var messages: [ChatMessage] = []
        var miniApp: MiniAppProject?
        /// The app of the shelf a new chat was opened to change.
        var miniAppID: MiniApp.ID?
        var agentMode: AgentMode = .chat
        var agentPending: AgentPendingEdits?
        var agentUndo: AgentProjectUndo?
        var contextSummary: String?
        var contextStartID: UUID?
    }

    /// Puts another chat on screen and brings back its draft.
    private func show(_ chat: OpenChat) {
        // An edit in progress belongs to the chat being left: give the
        // composer its own text back before it is put away.
        cancelEditing()
        stashDraft()
        dismissAttachmentNotice()

        currentConversationID = chat.id
        messages = chat.messages
        miniAppProject = chat.miniApp
        editedMiniAppID = chat.miniAppID
        agentMode = chat.agentMode
        agentRunNotice = nil
        agentPending = chat.agentPending
        agentUndo = chat.agentUndo
        agentLastChanges =
            chat.agentPending?.changes
            ?? chat.messages.last { !$0.fileChanges.isEmpty }?.fileChanges ?? []
        agentLiveProject = nil
        expandedReasoningIDs.removeAll()
        answerMeter = nil
        resetContextState(summary: chat.contextSummary, startID: chat.contextStartID)
        sessionDirty = false

        restoreDraft()
    }

    /// Starts an empty chat. The current transcript is already persisted after
    /// every turn; this also handles the case where generation is still running.
    ///
    /// - Parameter app: opens the chat in code mode on the files of this app.
    func startNewChat(changing app: MiniApp? = nil) async {
        guard !isBusy else { return }

        isLoadingConversation = true
        defer { isLoadingConversation = false }

        if isGenerating {
            stop()
            await generationTask?.value
        }

        persistConversation()

        // A prompt queued for a checkpoint that never loaded must survive the
        // reset: put it and its attachments back into the composer instead of
        // silently dropping what the user typed.
        restorePendingPromptToDraft(supportsImages: variant.supportsImages)
        show(
            OpenChat(
                miniApp: app?.project, miniAppID: app?.id, agentMode: app == nil ? .chat : .code))
        // The code mode samples in its own way.
        sessionDirty = app != nil
        await flushHistory()

        // A fresh chat must not inherit the previous download failure screen.
        if case .failed = phase {
            phase = .idle
            offersDownloadResume = false
        }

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
                metrics: message.metrics
                    ?? message.generatedTokens.map { AnswerMetrics(generatedTokens: $0) },
                toolActivities: message.toolActivities ?? [],
                fileChanges: message.fileChanges ?? [],
                attachments: message.attachments
                    ?? (message.images ?? []).map {
                        ChatAttachment.image(ChatImage(data: $0))
                    }
            )
        }

        let mode = stored.agentMode.flatMap(AgentMode.init(rawValue:)) ?? .chat
        // Rebuild the live session before swapping the screen. If the rebuild
        // fails, the user keeps the previous, still-consistent conversation
        // instead of sending the next prompt into another chat's context.
        if isReady {
            do {
                try await rebuildSession(
                    settings: sessionSettings(
                        settings, summary: stored.contextSummary, mode: mode),
                    history: Self.conversationTurns(
                        from: Self.modelView(
                            Self.visibleToModel(restored, from: stored.contextStartID),
                            mode: mode, hasProject: stored.miniApp != nil))
                )
            } catch {
                sessionErrorMessage = error.localizedDescription
                return
            }
        }

        persistConversation()
        restorePendingPromptToDraft(supportsImages: variant.supportsImages)
        let boundary = stored.contextStartID.flatMap { id in
            restored.contains { $0.id == id } ? id : nil
        }
        show(
            OpenChat(
                id: id, messages: restored, miniApp: stored.miniApp,
                agentMode: mode, agentPending: stored.agentPending,
                agentUndo: stored.agentUndo,
                contextSummary: boundary == nil ? nil : stored.contextSummary,
                contextStartID: boundary))
        await flushHistory()
    }

    /// Changes the sticky runtime mode from the mini-app bar. Only an idle
    /// chat may switch; the choice is saved with the current conversation and
    /// the first message of a new chat picks it up through
    /// `persistConversation`.
    func setAgentMode(_ mode: AgentMode) {
        guard !isGenerating, !isBusy, agentMode != mode else { return }
        agentMode = mode
        agentRunNotice = nil
        // Each mode reads the earlier answers in its own way and samples
        // with its own settings.
        sessionDirty = true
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

            pendingPrompt = nil
            pendingPromptAttachments = []
            show(OpenChat())
            await engine.clear()
        }

        conversations.removeAll { $0.id == id }
        conversationSearchIndex[id] = nil
        forgetDraft(id.uuidString)
        scheduleHistoryWrite(id)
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
                || message.stopReason == .interrupted
            guard hasContent else { return nil }
            return StoredChatMessage(
                role: message.role == .user ? "user" : "assistant",
                text: message.text,
                reasoning: message.reasoning,
                toolActivities: message.toolActivities.isEmpty ? nil : message.toolActivities,
                endedWithoutAnswer: message.endedWithoutAnswer ? true : nil,
                stopReason: message.stopReason?.rawValue,
                generatedTokens: message.metrics?.generatedTokens,
                id: message.id,
                attachments: attachments.isEmpty ? nil : attachments,
                fileChanges: message.fileChanges.isEmpty ? nil : message.fileChanges,
                // An old answer is saved the way it was read, or opening the
                // chat would count as a change.
                metrics: message.metrics.flatMap { $0.modelID == nil ? nil : $0 }
            )
        }
        guard !stored.isEmpty else { return }

        let now = Date()
        let savedID: UUID
        var isNewProject = miniAppProject != nil

        if let id = currentConversationID,
            let index = conversations.firstIndex(where: { $0.id == id })
        {
            // Re-saving an unchanged transcript must not bump `updatedAt`:
            // opening another chat or starting a new one would otherwise move
            // the current chat to the top of the sidebar.
            guard conversations[index].messages != stored
                || conversations[index].miniApp != miniAppProject
                || conversations[index].agentMode != agentMode.rawValue
                || conversations[index].agentPending != agentPending
                || conversations[index].agentUndo != agentUndo
                || conversations[index].contextSummary != contextSummary
                || conversations[index].contextStartID != contextStartID
            else { return }
            isNewProject = conversations[index].miniApp != miniAppProject
            conversations[index].messages = stored
            conversations[index].miniApp = miniAppProject
            conversations[index].agentMode = agentMode.rawValue
            conversations[index].agentPending = agentPending
            conversations[index].agentUndo = agentUndo
            conversations[index].contextSummary = contextSummary
            conversations[index].contextStartID = contextStartID
            conversations[index].updatedAt = now
            savedID = id
            conversationSearchIndex[id] = Self.searchText(
                title: conversations[index].title, messages: stored)
        } else {
            let id = UUID()
            savedID = id
            currentConversationID = id
            adoptNewChatDraft()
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
                    titleIsProvisional: true,
                    agentPending: agentPending,
                    agentUndo: agentUndo
                )
            )
            conversationSearchIndex[id] = Self.searchText(
                title: title, messages: stored)
        }

        conversations.sort { $0.updatedAt > $1.updatedAt }
        scheduleHistoryWrite(savedID)
        if isNewProject { onMiniAppSaved?(miniAppProject, savedID, editedMiniAppID) }
    }

    /// Keeps a chat above the date groups of the sidebar, or releases it.
    func setPinned(_ id: UUID, _ isPinned: Bool) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].isPinned = isPinned ? true : nil
        scheduleHistoryWrite(id)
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

    /// Queues the current state of one chat behind any earlier hand-off; a
    /// chat that is gone from `conversations` is deleted. The write itself
    /// runs in `ChatHistoryWriter`, not on the main actor.
    func scheduleHistoryWrite(_ id: UUID) {
        let snapshot = conversations.first { $0.id == id }
        enqueueHistory { writer in await writer.schedule(id, snapshot) }
    }

    func enqueueHistory(_ change: @escaping @Sendable (ChatHistoryWriter) async -> Void) {
        let previous = historyEnqueueTask
        let writer = historyWriter
        historyEnqueueTask = Task {
            await previous?.value
            await change(writer)
        }
    }

    /// Waits for the queued changes and writes them now. Generation completion,
    /// chat switches and backgrounding use this so no recent turn is lost.
    func flushHistory() async {
        saveOpenDraftNow()
        if let task = historyEnqueueTask {
            await task.value
        }
        await historyWriter.flush()
    }

    /// A failed write is worth an alert once, not after every turn.
    func observeHistoryFailures() {
        let report: @Sendable (String) -> Void = { [weak self] message in
            Task { @MainActor [weak self] in
                guard let self, self.historyErrorMessage == nil else { return }
                self.historyErrorMessage = message
            }
        }
        enqueueHistory { writer in await writer.setFailureHandler(report) }
    }
}
