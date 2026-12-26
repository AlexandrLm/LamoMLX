import Foundation
import os

/// What the model reads of the open chat: the turns after `contextStartID`
/// and a summary of the rest. Every session rebuild goes through here, so the
/// window never silently drops the system prompt.
extension ChatModel {
    // MARK: - Session inputs

    /// Settings handed to the engine: the user's own, with the summary of the
    /// dropped part folded into the system message, the family's drafter and,
    /// in code mode, sampling that suits code.
    /// The stored settings are never changed, so the settings screen still
    /// shows the user's prompt.
    func sessionSettings(_ base: GenerationSettings) -> GenerationSettings {
        sessionSettings(base, summary: contextSummary, mode: agentMode)
    }

    /// The same for a chat that is being opened and has its own summary.
    func sessionSettings(
        _ base: GenerationSettings, summary: String?, mode: AgentMode
    ) -> GenerationSettings {
        let isCode = agentRuntimeEnabled && mode == .code
        var copy = isCode ? base.forCode() : base
        // A new app is a finished one with changes (`AgentRecipe`). There is
        // little to think about, and a small model thinks for minutes.
        if isCode, miniAppProject == nil { copy.thinkingEnabled = false }
        copy.draftModelID = draftSelection[variant.familyID]
        if let summary, !summary.isEmpty {
            copy.systemPrompt = ChatContextPlanner.instructions(
                systemPrompt: base.systemPrompt, summary: summary)
        }
        return copy
    }

    /// The only way to rebuild a live session: the engine may drop the drafter
    /// on the way, and the settings card has to say so.
    func rebuildSession(
        settings: GenerationSettings, history: [ConversationTurn]
    ) async throws {
        try await engine.apply(settings: settings, history: history)
        draftState = await engine.draftState()
    }

    /// Turns the model replays from `transcript`, a prefix of the open chat
    /// (or a chat being opened). Messages before the boundary are left out.
    func modelTurns(from transcript: [ChatMessage]) -> [ConversationTurn] {
        Self.conversationTurns(
            from: modelView(Self.visibleToModel(transcript, from: contextStartID)))
    }

    /// The transcript as the current mode reads it: the agent has the files
    /// themselves and gets old answers without their copies, and the finished
    /// requests as a list (`AgentRuntimeSession.earlierRequests`).
    func modelView(_ transcript: [ChatMessage]) -> [ChatMessage] {
        Self.modelView(transcript, mode: agentMode, hasProject: miniAppProject != nil)
    }

    static func modelView(
        _ transcript: [ChatMessage], mode: AgentMode, hasProject: Bool
    ) -> [ChatMessage] {
        guard mode == .code, hasProject else { return transcript }
        return AgentTranscript.withoutDoneWork(transcript)
    }

    /// The part of `transcript` at or after `startID`. A prefix that ends
    /// before the boundary has nothing the model reads verbatim.
    static func visibleToModel(_ transcript: [ChatMessage], from startID: UUID?) -> [ChatMessage] {
        guard let startID else { return transcript }
        guard let index = transcript.firstIndex(where: { $0.id == startID }) else { return [] }
        return Array(transcript[index...])
    }

    // MARK: - Meter

    /// Share of the window by the engine's own count; nil before the first
    /// answer and after the session was rebuilt.
    var measuredContextFill: Double? {
        contextTokensUsed.map { min(1, Double($0) / Double(max(1, settings.contextTokens))) }
    }

    /// Share of the window the next turn starts with, from the engine's count
    /// when there is one, otherwise from the estimate.
    var contextFill: Double {
        measuredContextFill ?? (messages.isEmpty ? 0 : contextUsage().fraction)
    }

    /// What fills the window right now.
    ///
    /// - Parameters:
    ///   - fixed: `fixedContext` when the caller has it already: building the
    ///     schemas and the files of a project is too much for a screen that
    ///     asks twice a second.
    ///   - estimate: tokens of one message, for a caller with a cache.
    func contextUsage(
        fixed: ContextUsage? = nil,
        estimate: (ChatMessage) -> Int = { ChatContextPlanner.estimatedTokens(for: $0) }
    ) -> ContextUsage {
        let visible = modelView(Self.visibleToModel(messages, from: contextStartID))
        // The engine's count is as of the previous answer: the question being
        // answered and the answer so far come on top of it.
        let isAnswering = visible.last?.isStreaming == true
        let settled = isAnswering ? visible.dropLast(2) : visible[...]

        func adding(_ messages: ArraySlice<ChatMessage>, to usage: ContextUsage) -> ContextUsage {
            var usage = usage
            for message in messages {
                usage[message.role == .user ? .questions : .answers] += estimate(message)
                if message.role == .user { usage.turns += 1 }
            }
            usage[.answers] += Self.reasoningTokens(ofLast: messages)
            return usage
        }

        var usage = adding(settled, to: fixed ?? fixedContext).scaled(by: contextCalibration)
        if let contextTokensUsed {
            usage = usage.fitted(
                to: contextTokensUsed,
                usedTools: settled.contains { !$0.toolActivities.isEmpty })
        }
        guard isAnswering else { return usage }
        let current = adding(visible.suffix(2), to: ContextUsage(limit: usage.limit))
            .scaled(by: contextCalibration)
        for layer in [ContextUsage.Layer.questions, .answers] { usage[layer] += current[layer] }
        usage.turns += current.turns
        usage.isMeasured = false
        return usage
    }

    /// The reasoning of the newest answer is still in the window; the template
    /// leaves out that of the earlier ones.
    private static func reasoningTokens(ofLast messages: ArraySlice<ChatMessage>) -> Int {
        guard let last = messages.last, last.role == .assistant else { return 0 }
        return PromptComposition.estimatedTokens(last.reasoning)
    }

    /// Messages shown above the boundary that the model reads only as a summary.
    var summarizedMessageCount: Int {
        guard let contextStartID,
            let index = messages.firstIndex(where: { $0.id == contextStartID })
        else { return 0 }
        return index
    }

    /// System message, tool schemas and project files, which every turn carries.
    var fixedContext: ContextUsage {
        var usage = ContextUsage(limit: settings.contextTokens)
        usage[.instructions] = PromptComposition.estimatedTokens(
            PromptComposition.instructions(sessionSettings(settings)) ?? "")
        // The agent carries its instruction and file tools instead of the
        // network ones.
        if agentRuntimeEnabled, agentMode == .code {
            usage[.tools] = PromptComposition.estimatedTokens(
                PromptComposition.schemaText(AgentFileToolSet().schemas(for: .patching)))
            usage[.files] = PromptComposition.estimatedTokens(
                AgentPromptBuilder().context(
                    for: AgentWorkspace(project: miniAppProject),
                    contextTokens: settings.contextTokens))
        } else {
            usage[.tools] = PromptComposition.estimatedTokens(
                PromptComposition.toolSchemaText(
                    network: networkToolsEnabled, search: searchConfiguration.active))
            usage[.files] = PromptComposition.estimatedTokens(
                miniAppProject?.promptContext() ?? "")
        }
        return usage
    }

    var fixedContextTokens: Int { fixedContext.used }

    /// Learns how the estimate relates to the engine's real token count. Only
    /// a chat without tools calibrates: their results stay in the cache but are
    /// not in the transcript, so they would inflate the ratio.
    func recordContextUsage(_ info: InferenceInfo) {
        let used = info.cachedPromptTokens + info.promptTokens + info.generatedTokens
        guard used > 0 else { return }
        contextTokensUsed = used
        let visible = modelView(Self.visibleToModel(messages, from: contextStartID))
        guard visible.allSatisfy(\.toolActivities.isEmpty) else { return }
        let estimate =
            fixedContextTokens + Self.reasoningTokens(ofLast: visible[...])
            + visible.reduce(0) { $0 + ChatContextPlanner.estimatedTokens(for: $1) }
        contextCalibration = ChatContextPlanner.calibration(actual: used, estimated: estimate)
    }

    // MARK: - Compaction

    /// Before a turn: if the chat would overflow the window, moves the
    /// boundary forward and summarizes what it passed. Returns true when the
    /// boundary moved, so the caller must rebuild the session.
    ///
    /// - Parameter userIndex: index of the message being answered; only
    ///   earlier messages can be dropped.
    func compactContextIfNeeded(before userIndex: Int) async -> Bool {
        guard userIndex > 0, userIndex < messages.count else { return false }
        // The boundary may be a message the mode does not show, so it is
        // applied first.
        let earlier = modelView(
            Self.visibleToModel(Array(messages[..<userIndex]), from: contextStartID))
        let calibration = contextCalibration
        let tokens = earlier.map {
            Int(Double(ChatContextPlanner.estimatedTokens(for: $0)) * calibration)
        }
        let incoming = Int(
            Double(ChatContextPlanner.estimatedTokens(for: messages[userIndex])) * calibration)
        let window = settings.contextTokens
        guard
            let newStart = ChatContextPlanner.compactionStart(
                tokens: tokens,
                isUser: earlier.map { $0.role == .user },
                start: 0,
                fixedTokens: Int(Double(fixedContextTokens) * calibration),
                incomingTokens: incoming,
                reserve: ChatContextPlanner.answerReserve(
                    maxTokens: settings.maxTokens, window: window),
                window: window),
            newStart > 0
        else { return false }

        let dropped = Array(earlier[..<newStart])
        isCompactingContext = true
        defer { isCompactingContext = false }

        let prompt = ChatContextPlanner.summaryPrompt(
            previous: contextSummary, dropped: dropped)
        var summary: String?
        do {
            let raw = try await engine.complete(
                UtilityRequest(
                    prompt: prompt,
                    maxTokens: ChatContextPlanner.summaryMaxTokens,
                    contextTokens: 4_096))
            summary = ChatContextPlanner.cleanedSummary(raw)
        } catch is GPUWorkInterrupted {
            // The answer itself will be interrupted too; dropping turns
            // without a summary here would lose them for nothing.
            return false
        } catch {
            // Without a summary the turns are still dropped: an overflowing
            // window would evict the system prompt, which is worse.
            AppLog.settings.error(
                "Context summary failed: \(error.localizedDescription, privacy: .public)")
        }
        if Task.isCancelled { return false }

        if let summary {
            contextSummary = summary
        }
        contextStartID = newStart < earlier.count ? earlier[newStart].id : messages[userIndex].id
        contextTokensUsed = nil
        persistConversation()
        return true
    }

    /// Forgets the boundary when the messages it pointed at are gone.
    func resetContextIfBoundaryRemoved() {
        guard let contextStartID else { return }
        if !messages.contains(where: { $0.id == contextStartID }) {
            self.contextStartID = nil
            contextSummary = nil
        }
    }

    /// Clears per-chat context state for a fresh or newly opened chat.
    func resetContextState(summary: String? = nil, startID: UUID? = nil) {
        contextSummary = summary
        contextStartID = startID
        contextTokensUsed = nil
        contextCalibration = 1
        isCompactingContext = false
    }

    // MARK: - Title

    /// Asks the model for a short title once the first answer is in. Runs as
    /// a utility completion, so the next message preempts it.
    func generateTitleIfNeeded() {
        guard let id = currentConversationID,
            let conversation = conversations.first(where: { $0.id == id }),
            conversation.titleIsProvisional == true,
            let question = messages.first(where: { $0.role == .user }),
            let answer = messages.first(where: { $0.role == .assistant && !$0.text.isEmpty })
        else { return }

        let questionText =
            question.text.isEmpty
            ? question.attachments.map(\.name).joined(separator: ", ") : question.text
        let prompt = ChatContextPlanner.titlePrompt(
            question: questionText, answer: AgentTranscript.withoutFiles(answer.text))
        let engine = self.engine
        titleTask?.cancel()
        titleTask = Task { [weak self] in
            let raw = try? await engine.complete(
                UtilityRequest(
                    prompt: prompt, maxTokens: ChatContextPlanner.titleMaxTokens,
                    contextTokens: 2_048))
            guard let self, !Task.isCancelled else { return }
            self.titleTask = nil
            // An interrupted completion (the user sent the next message) is
            // retried after the next answer.
            guard let raw,
                let index = self.conversations.firstIndex(where: { $0.id == id })
            else { return }
            // A completed attempt settles the title, even an unusable one.
            self.conversations[index].titleIsProvisional = false
            if let title = ChatContextPlanner.cleanedTitle(raw) {
                self.conversations[index].title = title
                self.conversationSearchIndex[id] = Self.searchText(
                    title: title, messages: self.conversations[index].messages)
            }
            self.scheduleHistoryWrite(id)
        }
    }

    /// Renames a chat by hand; the model will not rename it afterwards.
    func renameConversation(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            let index = conversations.firstIndex(where: { $0.id == id })
        else { return }
        conversations[index].title = String(trimmed.prefix(80))
        conversations[index].titleIsProvisional = false
        conversationSearchIndex[id] = Self.searchText(
            title: conversations[index].title, messages: conversations[index].messages)
        scheduleHistoryWrite(id)
    }
}
