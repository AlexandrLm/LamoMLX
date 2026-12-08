import Foundation

extension ChatModel {
    func send() {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = pendingAttachments
        guard !prompt.isEmpty || !attachments.isEmpty,
            !isGenerating, !isBusy, !isProcessingAttachments, pendingPrompt == nil
        else { return }

        switch phase {
        case .ready:
            // Rebuild the live session first when the previous turn was stopped
            // or failed, when changed settings have not reached the engine, or
            // when the previous answer used tools. ChatSession keeps tool calls
            // in its internal transcript; replaying only the visible text keeps
            // the next chat template clean and preserves the dialogue.
            let lastAssistantUsedTools =
                messages.last(where: { $0.role == .assistant })
                .map { !$0.toolActivities.isEmpty } ?? false
            let syncHistory =
                sessionDirty || settingsNeedApply || lastAssistantUsedTools
                ? messages : nil
            draft = ""
            pendingAttachments = []
            messages.append(
                ChatMessage(role: .user, text: prompt, attachments: attachments))
            persistConversation()
            startGeneration(
                prompt: prompt, attachments: attachments, syncing: syncHistory)

        case .idle, .failed:
            // The model starts loading from this message. Keep the prompt in
            // memory and start the answer as soon as the session is ready.
            draft = ""
            pendingPrompt = prompt
            pendingPromptAttachments = attachments
            pendingAttachments = []
            isPreparingModel = true
            loadTask?.cancel()
            loadTask = Task { [weak self] in
                await self?.loadAndSendPending()
            }

        case .downloading, .loading:
            break
        }
    }

    /// Loads (and if necessary downloads) the checkpoint for the first prompt,
    /// then starts generation with that exact message. A failure keeps the
    /// prompt queued so `retry()` can continue where this left off.
    func loadAndSendPending() async {
        await load()
        isPreparingModel = false
        loadTask = nil

        guard !Task.isCancelled, isReady, let prompt = pendingPrompt else { return }
        let attachments = pendingPromptAttachments
        pendingPrompt = nil
        pendingPromptAttachments = []
        messages.append(
            ChatMessage(role: .user, text: prompt, attachments: attachments))
        persistConversation()
        startGeneration(prompt: prompt, attachments: attachments)
    }

    /// Re-runs the prompt that produced `id` after the model stopped before
    /// writing an answer. The failed assistant bubble is replaced by a fresh one.
    func retry(_ id: UUID) {
        guard isReady, !isGenerating, !isBusy,
            let index = messages.firstIndex(where: { $0.id == id }),
            !messages[index].isStreaming,
            let userIndex = messages[..<index].lastIndex(where: { $0.role == .user })
        else { return }

        let prompt = messages[userIndex].text
        let attachments = messages[userIndex].attachments
        // The failed or replaced answer must leave the live session too: rebuild
        // it from the transcript up to (not including) the prompt being re-sent.
        let syncHistory = Array(messages[..<userIndex])
        if let conversationID = currentConversationID {
            memory.removeTurnChunk(
                conversationID: conversationID, messageIndex: index)
        }
        messages.remove(at: index)
        expandedReasoningIDs.remove(id)
        startGeneration(
            prompt: prompt, attachments: attachments, syncing: syncHistory)
    }

    func startGeneration(
        prompt: String,
        attachments: [ChatAttachment],
        syncing history: [ChatMessage]? = nil
    ) {
        let images = attachments.flatMap(\.images).map(\.data)
        // The model sees the current folder before the new request. In code
        // mode the runtime shows a manifest; the old path still shows file
        // contents. Changes are committed only after the turn succeeds.
        let runtime =
            agentRuntimeEnabled && agentMode == .code
            ? AgentRuntimeSession.code(
                project: miniAppProject,
                contextTokens: settings.contextTokens)
            : nil
        let projectContext =
            runtime?.profile.promptBuilder.context(for: miniAppProject)
            ?? miniAppProject?.promptContext()

        let runID = UUID()
        currentRunID = runID
        isStopping = false
        agentRunNotice = nil
        agentLiveProject = nil
        if runtime != nil {
            agentLastChanges = []
        }
        lastTurnEnergy = nil
        let energyStart = EnergyProbe.snapshot()

        let assistantID = UUID()
        messages.append(
            ChatMessage(id: assistantID, role: .assistant, text: "", isStreaming: true))
        isGenerating = true

        let engine = self.engine

        generationTask = Task { [weak self] in
            guard let self else { return }

            // A toggle made just before Send must reach the engine before the
            // prompt is built, otherwise the answer uses stale tool settings.
            await self.networkSettingsTask?.value

            var tokensPerSecond: Double?
            var latestInfo: InferenceInfo?
            var wasCancelled = false

            // A stopped, failed or superseded turn left the engine session out
            // of sync with the transcript. Rebuild it before the model sees the
            // new prompt, so it never answers from phantom history.
            if let history {
                let attempted = self.settings
                do {
                    try await self.engine.apply(
                        settings: attempted,
                        history: Self.conversationTurns(from: history)
                    )
                    self.sessionDirty = false
                    if self.settings == attempted {
                        self.settingsNeedApply = false
                    }
                } catch {
                    self.setErrorMessage(error.localizedDescription, for: assistantID)
                    await self.finishStreaming(
                        runID: runID,
                        assistantID: assistantID,
                        cancelled: false,
                        tokensPerSecond: nil,
                        energyStart: energyStart,
                        runtime: runtime
                    )
                    return
                }
            }

            if Task.isCancelled {
                await self.finishStreaming(
                    runID: runID,
                    assistantID: assistantID,
                    cancelled: true,
                    tokensPerSecond: nil,
                    energyStart: energyStart,
                    runtime: runtime
                )
                return
            }

            // Coalesce streamed chunks so the observable transcript, and every
            // Markdown view reading it, updates at most every 40 ms.
            let clock = ContinuousClock()
            var pendingReasoning = ""
            var pendingText = ""
            var lastFlush = clock.now
            var lastLiveProjectFenceCount = 0
            // Tracked instead of reading `message.text.count`: counting
            // grapheme clusters is O(n), and the flush interval is consulted
            // for every streamed chunk.
            var visibleCharacters = 0

            /// A chat-mode answer can create the first project before the turn
            /// ends. Rebuild only when the fence set changes: while the same
            /// open block grows, the live project's files cannot change shape.
            /// The final answer is parsed again when the turn commits. Agent
            /// file writes are excluded: the bar appears from the answer text,
            /// not from a completed tool call.
            @MainActor func scanForLiveProjectIfNeeded() {
                guard runtime == nil,
                    self.miniAppProject == nil,
                    self.agentLiveProject == nil,
                    let index = self.messageIndex(assistantID)
                else { return }

                let text = self.messages[index].text
                // `components(separatedBy:)` would copy the whole answer into
                // substrings; this only walks bytes and counts fences.
                let fences = ChatModel.fenceCount(in: text)
                guard fences > 0, fences != lastLiveProjectFenceCount else {
                    return
                }

                lastLiveProjectFenceCount = fences
                guard
                    let project = MiniAppProject.updated(
                        from: text, existing: nil)
                else { return }
                self.agentLiveProject = project
            }

            @MainActor func flush() {
                if !pendingReasoning.isEmpty {
                    self.appendReasoning(pendingReasoning, to: assistantID)
                    pendingReasoning = ""
                }
                if !pendingText.isEmpty {
                    visibleCharacters += pendingText.count
                    self.append(pendingText, to: assistantID)
                    pendingText = ""
                    scanForLiveProjectIfNeeded()
                }
            }

            @MainActor func flushIfNeeded() {
                let now = clock.now
                // Long answers make Markdown parsing more expensive; backing
                // off to 80 ms keeps the tail from dominating the frame.
                let interval: Duration =
                    visibleCharacters > 4_000 ? .milliseconds(80) : .milliseconds(40)
                guard lastFlush.duration(to: now) >= interval else { return }
                flush()
                lastFlush = now
            }

            // Memory is a passive store: it never adds a block to the prompt.
            // The tool reads it through this closure, so the engine never opens
            // the database and only sees the tool result. A missing database
            // removes the tool instead of advertising a channel that cannot
            // return anything.
            let memorySearch: MemorySearchProvider? =
                self.memory.isAvailable
                ? Self.memorySearchProvider(for: self.memory)
                : nil

            // The engine owns the final order of the turn's data and question.
            let turn = PromptComposition.Turn(
                text: prompt,
                attachments: attachments,
                projectContext: projectContext)

            if Task.isCancelled {
                await self.finishStreaming(
                    runID: runID,
                    assistantID: assistantID,
                    cancelled: true,
                    tokensPerSecond: nil,
                    energyStart: energyStart,
                    runtime: runtime
                )
                return
            }

            do {
                for try await event in engine.stream(
                    turn: turn,
                    images: images,
                    memorySearch: memorySearch,
                    runtime: runtime
                ) {
                    if Task.isCancelled {
                        wasCancelled = true
                        break
                    }
                    switch event {
                    case .reasoning(let chunk):
                        pendingReasoning += chunk
                        flushIfNeeded()
                    case .text(let chunk):
                        pendingText += chunk
                        flushIfNeeded()
                    case .info(let info):
                        latestInfo = info
                        tokensPerSecond = info.tokensPerSecond
                    case .tool(let activity):
                        self.updateToolActivity(activity, in: assistantID)
                    }
                }
            } catch is CancellationError {
                // The user pressed stop; the partial answer stays in the transcript.
                wasCancelled = true
            } catch {
                // Keep the failure out of the answer text: it must not be
                // persisted or replayed as part of the model's reply.
                self.setErrorMessage(error.localizedDescription, for: assistantID)
            }

            if Task.isCancelled { wasCancelled = true }

            // Publish whatever is buffered, including a cancelled or failed turn.
            flush()

            await self.finishStreaming(
                runID: runID,
                assistantID: assistantID,
                cancelled: wasCancelled,
                tokensPerSecond: tokensPerSecond,
                energyStart: energyStart,
                info: latestInfo,
                runtime: runtime
            )
        }
    }

    /// Asks the running task to stop. State is reset by the task itself once it
    /// has unwound, so the UI never offers Send while the stream is still alive.
    func stop() {
        guard generationTask != nil else { return }
        isStopping = true
        generationTask?.cancel()
    }

    /// Counts triple-backtick fences without splitting the answer into
    /// substrings. Only the change matters to the live-project scan, so a
    /// run-based count is enough: every three consecutive backticks start one
    /// fence, and a longer closing marker still counts once.
    private static func fenceCount(in text: String) -> Int {
        var count = 0
        var run = 0
        for byte in text.utf8 {
            guard byte == 0x60 else {
                run = 0
                continue
            }
            run += 1
            if run == 3 {
                count += 1
                run = 0
            }
        }
        return count
    }

    /// Builds the engine's memory lookup outside the main actor. The closure
    /// must be `nonisolated @Sendable`, and only `await` hops back because
    /// `MemoryController` is main-actor isolated.
    nonisolated static func memorySearchProvider(
        for memory: MemoryController
    ) -> MemorySearchProvider {
        { query, limit in await memory.search(query: query, limit: limit) }
    }

    /// The streaming assistant is almost always the last message, so check it
    /// first instead of scanning the whole transcript every 40 ms.
    private func messageIndex(_ id: UUID) -> Int? {
        if messages.last?.id == id { return messages.count - 1 }
        return messages.firstIndex(where: { $0.id == id })
    }

    func append(_ chunk: String, to id: UUID) {
        guard let index = messageIndex(id) else { return }
        messages[index].appendText(chunk)
    }

    func setErrorMessage(_ message: String, for id: UUID) {
        guard let index = messageIndex(id) else { return }
        messages[index].errorMessage = message
    }

    func appendReasoning(_ chunk: String, to id: UUID) {
        guard let index = messageIndex(id) else { return }
        messages[index].reasoning += chunk
    }

    func updateToolActivity(_ activity: ToolActivity, in id: UUID) {
        guard let messageIndex = messageIndex(id) else { return }
        if let activityIndex = messages[messageIndex].toolActivities.firstIndex(
            where: { $0.id == activity.id }
        ) {
            messages[messageIndex].toolActivities[activityIndex] = activity
        } else {
            messages[messageIndex].toolActivities.append(activity)
        }
    }

    func finishStreaming(
        runID: UUID,
        assistantID: UUID,
        cancelled: Bool,
        tokensPerSecond: Double?,
        energyStart: EnergySnapshot,
        info: InferenceInfo? = nil,
        runtime: AgentRuntimeSession? = nil
    ) async {
        // A stale task must not touch state owned by a newer generation.
        guard currentRunID == runID else { return }

        lastTurnEnergy = EnergyProbe.turnEnergy(since: energyStart)

        // The engine rolls a cancelled or failed turn out of its transcript, so
        // the next prompt must rebuild the session from what the user sees.
        if cancelled || messages.first(where: { $0.id == assistantID })?.errorMessage != nil {
            sessionDirty = true
        }

        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            messages[index].isStreaming = false
            messages[index].tokensPerSecond = info?.tokensPerSecond ?? tokensPerSecond
            messages[index].stopReason = info?.stopReason
            messages[index].generatedTokens = info?.generatedTokens
            // A turn that produced no visible text (for example, it was stopped
            // immediately) would otherwise leave an empty bubble behind. A turn
            // that only reasoned or ran tools still has something to show.
            if cancelled {
                for activityIndex in messages[index].toolActivities.indices
                where messages[index].toolActivities[activityIndex].state == .running {
                    messages[index].toolActivities[activityIndex] =
                        messages[index].toolActivities[activityIndex].replacing(state: .failed)
                }
            }

            if messages[index].text.isEmpty, messages[index].reasoning.isEmpty,
                messages[index].toolActivities.isEmpty,
                messages[index].errorMessage == nil
            {
                expandedReasoningIDs.remove(assistantID)
                messages.remove(at: index)
            } else if !cancelled, messages[index].errorMessage == nil,
                messages[index].text.isEmpty
            {
                // The stream ended on its own while still thinking: either the
                // max-token budget ran out or the model stopped without answering.
                messages[index].endedWithoutAnswer = true
            }
        }

        // A cancelled or truncated answer may contain half a file. Only a
        // complete successful answer can change the project folder. The legacy
        // path merges fenced files; the code runtime commits its staging copy.
        let finishedMessage = messages.first(where: { $0.id == assistantID })
        let runResult = runtime?.context.result()
        let succeeded =
            !cancelled && finishedMessage?.errorMessage == nil
            && finishedMessage?.stopReason != .length
            && ((finishedMessage?.text.isEmpty == false)
                || (runResult?.isEmpty == false))

        if let runResult {
            if succeeded {
                let previousProject = miniAppProject
                let commit = runResult.committing(into: miniAppProject)
                agentLastChanges = runResult.changes(conflicts: commit.conflicts)
                if !runResult.isEmpty {
                    if let project = commit.project {
                        miniAppProject = project
                        if project != previousProject {
                            agentUndo = AgentProjectUndo(project: previousProject)
                        }
                    } else {
                        agentRunNotice = .changesDiscarded
                    }
                }
                if !commit.conflicts.isEmpty {
                    agentRunNotice = .conflicts(commit.conflicts)
                }
            } else {
                agentLastChanges = []
                if !runResult.isEmpty {
                    agentRunNotice = .changesDiscarded
                }
            }
        } else if succeeded, let finishedMessage,
            let updated = MiniAppProject.updated(
                from: finishedMessage.text,
                existing: miniAppProject),
            updated != miniAppProject
        {
            miniAppProject = updated
            agentLastChanges = []
            agentUndo = nil
            if agentRuntimeEnabled, updated.isRunnable {
                // The next turn can edit the new project with file tools.
                agentMode = .code
            }
        }

        agentLiveProject = nil
        persistConversation()
        await flushHistory()

        let failed = messages.first { $0.id == assistantID }?.errorMessage != nil
        if !cancelled, !failed, let conversationID = currentConversationID {
            // Every successful turn is stored, without an LLM call. Fact
            // extraction is a separate channel and also only writes rows;
            // neither path touches the next prompt.
            memory.indexTurn(
                conversationID: conversationID, messages: messages)
            memory.enqueueExtraction(
                conversationID: conversationID, messages: messages)
        }

        isGenerating = false
        isStopping = false
        generationTask = nil
        currentRunID = nil
        applySettingsIfNeeded()
    }
}
