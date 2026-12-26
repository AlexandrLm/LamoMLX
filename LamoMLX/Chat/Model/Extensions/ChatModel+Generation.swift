import Foundation

extension ChatModel {
    func send() {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = pendingAttachments
        guard !prompt.isEmpty || !attachments.isEmpty,
            !isGenerating, !isBusy, !isProcessingAttachments, pendingPrompt == nil
        else { return }

        switch phase {
        case .downloading, .loading: return
        default: break
        }

        // The first message asks for an app: nobody should have to know that
        // there is a mode for it.
        if agentRuntimeEnabled, agentMode == .chat, messages.isEmpty, miniAppProject == nil,
            attachments.isEmpty, AppRequestDetector.asksForApp(prompt)
        {
            agentMode = .code
            sessionDirty = true
        }

        // Sending an edit replaces the edited message and everything after
        // it; the session is rebuilt from what is left.
        let replacedTurns = truncateForEditing()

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
                sessionDirty || settingsNeedApply || lastAssistantUsedTools || replacedTurns
                    // Each code turn carries its own list of files; the lists
                    // of earlier turns must not stay in the session.
                    || (agentRuntimeEnabled && agentMode == .code && !messages.isEmpty)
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
        // So must its files, or the task would be done twice over.
        forgetAgentWork(of: [id])
        messages.remove(at: index)
        expandedReasoningIDs.remove(id)
        startGeneration(
            prompt: prompt, attachments: attachments, syncing: syncHistory)
    }

    func startGeneration(
        prompt: String,
        attachments: [ChatAttachment],
        syncing history: [ChatMessage]? = nil,
        continuing continuedID: UUID? = nil
    ) {
        let images = attachments.flatMap(\.images).map(\.data)
        // The model sees the current folder before the new request. In code
        // mode the runtime shows a manifest; the old path still shows file
        // contents. Changes are committed only after the turn succeeds.
        let runtime =
            agentRuntimeEnabled && agentMode == .code
            ? AgentRuntimeSession.code(
                project: miniAppProject,
                resuming: agentPending?.result,
                earlierRequests: AgentTranscript.doneRequests(in: messages),
                contextTokens: settings.contextTokens)
            : nil
        let projectContext: String? =
            if let runtime {
                runtime.profile.promptBuilder.context(
                    for: runtime.context.workspace,
                    journal: continuedID == nil
                        ? [] : agentPending?.changes.map { "Changed \($0.path)" } ?? [],
                    earlier: runtime.earlierRequests, request: prompt, contextTokens: settings.contextTokens)
            } else {
                miniAppProject?.promptContext()
            }

        let runID = UUID()
        currentRunID = runID
        isStopping = false
        agentRunNotice = nil
        agentLiveProject = nil
        lastTurnEnergy = nil
        let energyStart = EnergyProbe.snapshot()

        let assistantID: UUID
        if let continuedID, let index = messageIndex(continuedID) {
            // A continuation streams into the cut answer instead of a new one.
            assistantID = continuedID
            messages[index].isStreaming = true
            messages[index].stopReason = nil
            messages[index].endedWithoutAnswer = false
            messages[index].errorMessage = nil
        } else {
            assistantID = UUID()
            messages.append(
                ChatMessage(id: assistantID, role: .assistant, text: "", isStreaming: true))
        }
        isGenerating = true

        let engine = self.engine

        generationTask = Task { [weak self] in
            guard let self else { return }

            // A toggle made just before Send must reach the engine before the
            // prompt is built, otherwise the answer uses stale tool settings.
            await self.networkSettingsTask?.value

            var tokensPerSecond: Double?
            var latestInfo: InferenceInfo?
            // A turn with tools is several generations; the engine reports
            // each of them on its own.
            var generatedTokens = 0
            var wasCancelled = false
            var wasInterrupted = false
            var history = history
            var runtime = runtime
            var projectContext = projectContext

            // A chat about to outgrow the window drops its oldest turns into
            // a summary first; the session is then rebuilt without them.
            if continuedID == nil,
                let answerIndex = self.messageIndex(assistantID), answerIndex > 0,
                await self.compactContextIfNeeded(before: answerIndex - 1)
            {
                history = Array(self.messages[..<(answerIndex - 1)])
            }

            // A new app starts from a sample. What its entries consist of is a
            // short question, and small models answer it better than they edit
            // the line in the middle of a file.
            if let session = runtime, session.context.workspace.manifest().isEmpty {
                let words = await self.sampleWords(for: prompt)
                runtime?.sampleWords = words
                if !words.isEmpty {
                    projectContext = session.profile.promptBuilder.context(
                        for: session.context.workspace, request: prompt,
                        contextTokens: self.settings.contextTokens, sampleWords: words)
                }
            }

            // A stopped, failed or superseded turn left the engine session out
            // of sync with the transcript. Rebuild it before the model sees the
            // new prompt, so it never answers from phantom history.
            if let history {
                let attempted = self.settings
                do {
                    try await self.rebuildSession(
                        settings: self.sessionSettings(attempted),
                        history: self.modelTurns(from: history)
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

            // The continuation request is not part of the visible transcript,
            // so the next turn rebuilds the session from what the user sees.
            if continuedID != nil {
                self.sessionDirty = true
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
            // Text before and after a tool call are two paragraphs. The blank
            // lines models put around their calls are not part of the answer.
            // An answer that was cut off goes on in the middle of a line.
            var startsParagraph = runtime != nil || !self.hasText(assistantID)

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
                        if startsParagraph {
                            let start = chunk.drop(while: \.isWhitespace)
                            guard !start.isEmpty else { continue }
                            startsParagraph = false
                            if self.hasText(assistantID) { pendingText += "\n\n" }
                            pendingText += start
                        } else {
                            pendingText += chunk
                        }
                        flushIfNeeded()
                    case .info(let info):
                        latestInfo = info
                        generatedTokens += info.generatedTokens
                        tokensPerSecond = info.tokensPerSecond
                    case .tool(let activity):
                        flush()
                        startsParagraph = true
                        self.updateToolActivity(activity, in: assistantID)
                    case .restartText:
                        flush()
                        startsParagraph = true
                        self.removeText(of: assistantID)
                    }
                }
            } catch is CancellationError {
                // The user pressed stop; the partial answer stays in the transcript.
                wasCancelled = true
            } catch is GPUWorkInterrupted {
                // Not a failure: the answer can be continued on return.
                wasCancelled = true
                wasInterrupted = true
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
                generatedTokens: latestInfo == nil ? nil : generatedTokens,
                runtime: runtime,
                interrupted: wasInterrupted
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

    /// The streaming assistant is almost always the last message, so check it
    /// first instead of scanning the whole transcript every 40 ms.
    private func messageIndex(_ id: UUID) -> Int? {
        if messages.last?.id == id { return messages.count - 1 }
        return messages.firstIndex(where: { $0.id == id })
    }

    private func hasText(_ id: UUID) -> Bool {
        messageIndex(id).map { !messages[$0].text.isEmpty } ?? false
    }

    func append(_ chunk: String, to id: UUID) {
        guard let index = messageIndex(id) else { return }
        messages[index].appendText(chunk)
    }

    private func removeText(of id: UUID) {
        guard let index = messageIndex(id) else { return }
        messages[index].clearText()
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
        generatedTokens: Int? = nil,
        runtime: AgentRuntimeSession? = nil,
        interrupted: Bool = false
    ) async {
        // A stale task must not touch state owned by a newer generation.
        guard currentRunID == runID else { return }

        lastTurnEnergy = EnergyProbe.turnEnergy(since: energyStart)

        // The engine rolls a cancelled or failed turn out of its transcript, so
        // the next prompt must rebuild the session from what the user sees.
        if cancelled || messages.first(where: { $0.id == assistantID })?.errorMessage != nil {
            sessionDirty = true
        }

        if !cancelled, let info,
            let finished = messages.first(where: { $0.id == assistantID }),
            finished.errorMessage == nil
        {
            recordContextUsage(info, usedTools: !finished.toolActivities.isEmpty)
        } else {
            contextTokensUsed = nil
        }

        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            Self.moveStrayReasoning(in: &messages[index])
            messages[index].isStreaming = false
            messages[index].tokensPerSecond = info?.tokensPerSecond ?? tokensPerSecond
            messages[index].stopReason = interrupted ? .interrupted : info?.stopReason
            messages[index].generatedTokens = generatedTokens ?? info?.generatedTokens
            messages[index].draftTokensPerPass = info?.draft?.tokensPerPass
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

            if interrupted {
                // Stays on screen even when empty: its notice offers to go on.
                messages[index].endedWithoutAnswer = messages[index].text.isEmpty
            } else if messages[index].text.isEmpty, messages[index].reasoning.isEmpty,
                messages[index].toolActivities.isEmpty,
                messages[index].errorMessage == nil,
                // The card with staged files needs its message.
                runtime?.context.result().isEmpty ?? true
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

        let finishedMessage = messages.first(where: { $0.id == assistantID })
        if let runtime {
            settleAgentTurn(runtime, messageID: assistantID, wasStopped: cancelled)
        } else if !cancelled, let finishedMessage, finishedMessage.errorMessage == nil,
            finishedMessage.stopReason != .length
        {
            // A cut answer may contain half a file, so only a complete one
            // changes the project.
            adoptPrintedProject(from: finishedMessage)
        }
        let succeeded =
            !cancelled && finishedMessage?.errorMessage == nil
            && finishedMessage?.text.isEmpty == false

        agentLiveProject = nil
        persistConversation()
        await flushHistory()

        isGenerating = false
        isStopping = false
        generationTask = nil
        currentRunID = nil
        applySettingsIfNeeded()
        if succeeded {
            generateTitleIfNeeded()
        }
    }

    /// LFM3 with reasoning off sometimes thinks in plain text and closes it
    /// with a stray `</think>`: the text before the tag belongs in the
    /// reasoning block, not in the answer the next turn replays.
    static func moveStrayReasoning(in message: inout ChatMessage) {
        guard message.text.contains("</think>") else { return }
        let split = AnswerCleanup.splitReasoning(message.text)
        let answer = split.answer.isEmpty ? split.reasoning : split.answer
        let moved = split.answer.isEmpty ? "" : split.reasoning
        if !moved.isEmpty {
            message.reasoning += (message.reasoning.isEmpty ? "" : "\n\n") + moved
        }
        message = ChatMessage(
            id: message.id, role: message.role, text: answer, reasoning: message.reasoning,
            errorMessage: message.errorMessage, isStreaming: message.isStreaming,
            endedWithoutAnswer: message.endedWithoutAnswer,
            tokensPerSecond: message.tokensPerSecond, stopReason: message.stopReason,
            generatedTokens: message.generatedTokens,
            draftTokensPerPass: message.draftTokensPerPass, toolActivities: message.toolActivities,
            fileChanges: message.fileChanges, attachments: message.attachments)
    }

    // MARK: - Continue

    /// Model-facing request for the rest of a cut answer.
    static let continuationPrompt =
        "Continue your previous answer exactly where it stopped. "
        + "Do not repeat anything already written and do not add a preface."

    /// The newest answer was cut by the token limit or by the app going to
    /// the background, with text in it.
    func canContinue(_ id: UUID) -> Bool {
        guard let message = messages.last, message.id == id,
            message.role == .assistant, !message.isStreaming,
            !message.text.isEmpty,
            message.stopReason == .length || message.stopReason == .interrupted
        else { return false }
        return true
    }

    /// Streams the rest of an answer cut by the token limit into the same
    /// message. The session is rebuilt with the cut answer as the last turn.
    func continueAnswer(_ id: UUID) {
        if canContinueAgentTurn(id) {
            continueAgentTurn(id)
            return
        }
        guard isReady, !isGenerating, !isBusy, canContinue(id) else { return }
        startGeneration(
            prompt: Self.continuationPrompt, attachments: [],
            syncing: messages, continuing: id)
    }

    // MARK: - Editing

    /// Puts a sent message back into the composer. Sending it replaces that
    /// message and everything after it.
    func beginEditing(_ id: UUID) {
        guard !isGenerating, !isBusy, pendingPrompt == nil,
            let message = messages.first(where: { $0.id == id }),
            message.role == .user
        else { return }
        if editingMessageID == nil {
            draftBeforeEditing = (draft, pendingAttachments)
        }
        editingMessageID = id
        draft = message.text
        pendingAttachments = message.attachments
    }

    /// Leaves editing and gives the composer back what it held before.
    func cancelEditing() {
        guard editingMessageID != nil else { return }
        editingMessageID = nil
        let saved = draftBeforeEditing
        draftBeforeEditing = nil
        draft = saved?.text ?? ""
        pendingAttachments = saved?.attachments ?? []
    }

    /// Removes the edited message and the turns after it. Returns true when
    /// something was removed, so the session must be rebuilt.
    private func truncateForEditing() -> Bool {
        guard let editingID = editingMessageID else { return false }
        editingMessageID = nil
        draftBeforeEditing = nil
        guard let index = messages.firstIndex(where: { $0.id == editingID }) else {
            return false
        }
        let removed = Set(messages[index...].map(\.id))
        expandedReasoningIDs.subtract(removed)
        forgetAgentWork(of: removed)
        messages.removeSubrange(index...)
        resetContextIfBoundaryRemoved()
        contextTokensUsed = nil
        sessionDirty = true
        return true
    }
}
