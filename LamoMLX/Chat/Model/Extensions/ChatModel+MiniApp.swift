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
}
