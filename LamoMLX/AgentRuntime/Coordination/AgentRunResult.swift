import Foundation

/// What one agent turn changed. `ChatModel` commits this only after a
/// successful, non-truncated answer.
nonisolated struct AgentRunResult: Sendable, Equatable {
    let baseline: [String: String]
    let changed: [String: String]

    var isEmpty: Bool { changed.isEmpty }

    var changedPaths: [String] { changed.keys.sorted() }
}

nonisolated struct AgentCommitResult: Sendable, Equatable {
    let project: MiniAppProject?
    let conflicts: [String]
}

extension AgentRunResult {
    /// Applies the turn to the live project. Paths edited by the user while the
    /// model was running are skipped and reported as conflicts; every other
    /// file, including untouched user edits, is preserved.
    func committing(into project: MiniAppProject?) -> AgentCommitResult {
        guard !changed.isEmpty else {
            return AgentCommitResult(project: project, conflicts: [])
        }

        var byPath: [String: MiniAppFile] = [:]
        for file in project?.files ?? [] {
            byPath[file.path] = file
        }

        var conflicts: [String] = []
        for path in changed.keys.sorted() {
            let current = byPath[path]?.content
            guard current == baseline[path] else {
                conflicts.append(path)
                continue
            }
            guard let file = MiniAppFile(path: path, content: changed[path] ?? "")
            else {
                conflicts.append(path)
                continue
            }
            byPath[path] = file
        }

        let existingPaths = (project?.files ?? []).map(\.path)
        let addedPaths = byPath.keys
            .filter { !existingPaths.contains($0) }
            .sorted()
        let files = existingPaths.compactMap { byPath[$0] }
            + addedPaths.compactMap { byPath[$0] }
        let updated = MiniAppProject(files: files)

        // A brand-new project is only committed when it can actually run.
        // There is no delete operation, so an existing entry HTML cannot be
        // lost by a commit.
        if project == nil, !updated.isRunnable {
            return AgentCommitResult(project: nil, conflicts: conflicts)
        }
        if updated.files.isEmpty {
            return AgentCommitResult(project: project, conflicts: conflicts)
        }
        return AgentCommitResult(project: updated, conflicts: conflicts)
    }
}
