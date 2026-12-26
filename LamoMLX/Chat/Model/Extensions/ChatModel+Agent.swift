import Foundation
import os

/// The agent's work on the project: applying, keeping aside and taking back.
extension ChatModel {
    // MARK: - Start of a turn

    /// Empty when the sample needs none or the answer is of no use: the model
    /// then changes the sample on its own.
    func sampleWords(for request: String) async -> [String] {
        guard let question = AgentRecipe.matching(request).question(for: request) else { return [] }
        do {
            return AgentRecipe.words(in: try await engine.complete(question))
        } catch {
            AppLog.model.error(
                "Could not fill the sample: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    // MARK: - End of a turn

    /// Decides what happens to the files a code turn staged. Every staged file
    /// is complete, so nothing is thrown away: a finished turn is applied. An
    /// unfinished one, and one that would break a working app, waits for the
    /// person.
    func settleAgentTurn(
        _ runtime: AgentRuntimeSession, messageID: UUID, wasStopped: Bool
    ) {
        agentPending = nil
        let message = messages.first { $0.id == messageID }
        var result = runtime.context.result()

        // Small models sometimes print the file instead of writing it.
        if result.isEmpty, !wasStopped, message?.errorMessage == nil,
            message?.stopReason != .length, let text = message?.text,
            let printed = AgentRunResult.printed(
                in: text, for: miniAppProject, acceptsUnnamedPage: true)
        {
            result = printed
        }
        guard !result.isEmpty else {
            agentLastChanges = []
            return
        }

        let reason: AgentPendingEdits.Reason? =
            if wasStopped { .stopped }
            else if message?.errorMessage != nil { .failed }
            else if runtime.context.brokeTheApp { .broken }
            else if message?.stopReason == .length, !runtime.context.newProblems().isEmpty { .broken }
            else { nil }

        if let reason {
            keepAgentEdits(result, messageID: messageID, reason: reason)
            return
        }
        let isNew = miniAppProject == nil
        applyAgentEdits(result, messageID: messageID)
        if isNew, let project = miniAppProject,
            let index = messages.firstIndex(where: { $0.id == messageID }),
            let request = messages[..<index].last(where: { $0.role == .user })?.text,
            AgentRequestCheck.isSample(project, for: request)
        {
            agentRunNotice = .sampleLeft
        }
    }

    private func keepAgentEdits(
        _ result: AgentRunResult, messageID: UUID, reason: AgentPendingEdits.Reason
    ) {
        agentPending = AgentPendingEdits(messageID: messageID, reason: reason, result: result)
        agentLastChanges = result.changes()
    }

    private func applyAgentEdits(
        _ result: AgentRunResult, messageID: UUID, previousMode: AgentMode? = nil
    ) {
        let commit = result.committing(into: miniAppProject)
        guard let project = commit.project else {
            // Scripts without a page to run them in.
            keepAgentEdits(result, messageID: messageID, reason: .broken)
            return
        }
        let changes = result.changes(conflicts: commit.conflicts)
        agentPending = nil
        agentLastChanges = changes
        agentRunNotice = commit.conflicts.isEmpty ? nil : .conflicts(commit.conflicts)
        if let index = messages.firstIndex(where: { $0.id == messageID }) {
            messages[index].fileChanges = changes
            // The files are the answer, with or without a closing sentence.
            messages[index].endedWithoutAnswer = false
        }
        if project != miniAppProject {
            miniAppProject = project
            agentUndo = AgentProjectUndo(
                messageID: messageID, result: result, previousMode: previousMode ?? agentMode)
        }
    }

    /// A chat answer that contains the first files of a mini app, or new
    /// versions of its files.
    func adoptPrintedProject(from message: ChatMessage) {
        guard let result = AgentRunResult.printed(in: message.text, for: miniAppProject) else {
            return
        }
        applyAgentEdits(result, messageID: message.id, previousMode: agentMode)
        if agentRuntimeEnabled, miniAppProject?.isRunnable == true {
            // The next turn can edit the new project with file tools.
            setModeAfterProject()
        }
    }

    private func setModeAfterProject() {
        guard agentMode != .code else { return }
        agentMode = .code
        // The live session still holds the whole page as chat text.
        sessionDirty = true
    }

    // MARK: - Decisions of the person

    var canDecideOnAgentEdits: Bool {
        agentPending != nil && !isGenerating && !isBusy
    }

    func applyPendingEdits() {
        guard canDecideOnAgentEdits, let pending = agentPending else { return }
        applyAgentEdits(pending.result, messageID: pending.messageID)
        persistConversation()
    }

    func discardPendingEdits() {
        guard canDecideOnAgentEdits else { return }
        agentPending = nil
        agentLastChanges = []
        persistConversation()
    }

    /// Whether the turn behind `id` left edits it can go on from.
    func canContinueAgentTurn(_ id: UUID) -> Bool {
        agentPending?.messageID == id && isReady && canDecideOnAgentEdits
            && messages.last?.id == id && agentMode == .code && agentRuntimeEnabled
    }

    /// Runs the same request again on top of the staged files, into the same
    /// message.
    func continueAgentTurn(_ id: UUID) {
        guard canContinueAgentTurn(id),
            let index = messages.firstIndex(where: { $0.id == id }),
            let userIndex = messages[..<index].lastIndex(where: { $0.role == .user })
        else { return }
        startGeneration(
            prompt: messages[userIndex].text, attachments: messages[userIndex].attachments,
            syncing: Array(messages[..<userIndex]), continuing: id)
    }

    func canUndoAgentChanges(of id: UUID) -> Bool {
        agentUndo?.messageID == id && !isGenerating && !isBusy
    }

    /// Takes back the last applied turn. Files the person has edited since
    /// keep their version and are named in the notice.
    func undoAgentChanges() {
        guard !isGenerating, !isBusy else { return }
        revertAgentChanges()
        persistConversation()
    }

    /// The part of undo that also runs while a retry is being prepared.
    func revertAgentChanges() {
        guard let undo = agentUndo else { return }
        let reverted = undo.result.reversed.merged(into: miniAppProject)
        miniAppProject = reverted.project
        agentUndo = nil
        agentLastChanges = []
        agentLiveProject = nil
        agentRunNotice = reverted.conflicts.isEmpty ? nil : .editsKept(reverted.conflicts)
        if miniAppProject == nil { agentMode = undo.previousMode }
        if let index = messages.firstIndex(where: { $0.id == undo.messageID }) {
            messages[index].fileChanges = []
        }
        sessionDirty = true
    }

    /// Before a turn is replaced: its files go with it.
    func forgetAgentWork(of ids: Set<UUID>) {
        if let pending = agentPending, ids.contains(pending.messageID) {
            agentPending = nil
            agentLastChanges = []
        }
        if let undo = agentUndo, ids.contains(undo.messageID) {
            revertAgentChanges()
        }
    }

    /// The card with files under an answer, if the answer has touched any.
    func agentCard(for message: ChatMessage) -> AgentCardState? {
        guard message.role == .assistant, !message.isStreaming else { return nil }
        let isLocked = isGenerating || isBusy
        if let pending = agentPending, pending.messageID == message.id {
            return AgentCardState(
                status: .pending(pending.reason, canContinue: canContinueAgentTurn(message.id)),
                changes: agentLastChanges, isLocked: isLocked)
        }
        guard !message.fileChanges.isEmpty else { return nil }
        return AgentCardState(
            status: .applied(canUndo: agentUndo?.messageID == message.id),
            changes: message.fileChanges, isLocked: isLocked)
    }

    // MARK: - Files edited by hand

    /// Saves a direct edit from the project file browser. The next agent turn
    /// sees the new content in its copy of the folder.
    func updateMiniAppFile(path: String, content: String) {
        guard let project = miniAppProject,
            let existing = project.file(named: path),
            existing.content != content,
            let updatedFile = MiniAppFile(path: existing.path, content: content)
        else { return }

        miniAppProject = project.merging([updatedFile])
        persistConversation()
    }

    /// Whether the app survives without this file.
    func canDeleteMiniAppFile(_ path: String) -> Bool {
        guard !isGenerating, !isBusy, let project = miniAppProject else { return false }
        return project.files.count > 1 && project.removing(path).isRunnable
    }

    func deleteMiniAppFile(_ path: String) {
        guard canDeleteMiniAppFile(path), let project = miniAppProject else { return }
        miniAppProject = project.removing(path)
        persistConversation()
    }

    // MARK: - Errors of the running app

    var canAskToFix: Bool {
        agentRuntimeEnabled && miniAppProject != nil && !isGenerating && !isBusy
    }

    /// Sends an error the page reported to the agent. A draft the person is
    /// writing is left alone: the request joins it and waits.
    func askToFix(_ error: String) {
        guard canAskToFix else { return }
        setAgentMode(.code)
        let request = String(localized: "Исправь ошибку в мини-приложении: \(error)")
        let isComposerEmpty = draft.isEmpty && pendingAttachments.isEmpty
        draft = Self.mergeDraft(draft, with: request)
        if isComposerEmpty { send() }
    }
}
