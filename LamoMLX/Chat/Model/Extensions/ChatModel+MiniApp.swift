import Foundation

extension ChatModel {
    /// Saves a direct edit from the project file browser. The next agent turn
    /// receives the new content in its mini-app project context.
    func updateMiniAppFile(path: String, content: String) {
        guard let project = miniAppProject,
            let existing = project.file(named: path),
            existing.content != content,
            let updatedFile = MiniAppFile(path: existing.path, content: content)
        else { return }

        miniAppProject = project.merging([updatedFile])
        persistConversation()
    }

    /// Restores the project as it was before the most recent successful agent
    /// commit. The snapshot is one step and lives only in memory.
    func undoAgentChanges() {
        guard let undo = agentUndo, !isGenerating, !isBusy else { return }
        miniAppProject = undo.project
        agentUndo = nil
        agentLastChanges = []
        agentLiveProject = nil
        agentRunNotice = nil
        persistConversation()
    }
}
