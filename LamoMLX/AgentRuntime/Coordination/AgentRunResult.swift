import Foundation

/// What one agent turn changed. `ChatModel` commits it after a complete answer
/// and keeps it aside, saved with the chat, when the turn was cut short.
nonisolated struct AgentRunResult: Codable, Sendable, Equatable {
    let baseline: [String: String]
    let changed: [String: String]
    /// Paths of the baseline the agent removed.
    let deleted: Set<String>

    init(baseline: [String: String], changed: [String: String], deleted: Set<String> = []) {
        self.baseline = baseline
        self.changed = changed
        self.deleted = deleted
    }

    init(baseline: [String: String], current: [String: String]) {
        self.init(
            baseline: baseline,
            changed: current.filter { baseline[$0.key] != $0.value },
            deleted: Set(baseline.keys).subtracting(current.keys))
    }

    var isEmpty: Bool { changed.isEmpty && deleted.isEmpty }

    var changedPaths: [String] { (Array(changed.keys) + deleted).sorted() }
}

nonisolated struct AgentCommitResult: Sendable, Equatable {
    let project: MiniAppProject?
    let conflicts: [String]
}

/// One changed file, as the chat and the workspace list it. Counts are
/// line-level insertions and deletions between the turn baseline and the
/// staged content.
nonisolated struct AgentFileChange: Identifiable, Codable, Equatable, Sendable {
    nonisolated enum Status: String, Codable, Equatable, Sendable {
        case added
        case modified
        case deleted
        case conflict
    }

    let path: String
    let addedLines: Int
    let removedLines: Int
    let status: Status

    var id: String { path }
}

nonisolated extension AgentRunResult {
    /// Summarizes the staged content for the workspace. A conflict keeps the
    /// counts of the agent's proposed version but is labelled separately,
    /// because that version was not applied.
    func changes(conflicts: [String] = []) -> [AgentFileChange] {
        let conflictPaths = Set(conflicts)
        return changedPaths.map { path in
            let old = baseline[path]
            let new = changed[path] ?? ""
            let (added, removed) = AgentLineDiff.counts(from: old ?? "", to: new)

            let status: AgentFileChange.Status
            if conflictPaths.contains(path) {
                status = .conflict
            } else if deleted.contains(path) {
                status = .deleted
            } else if old == nil {
                status = .added
            } else {
                status = .modified
            }

            return AgentFileChange(
                path: path,
                addedLines: added,
                removedLines: removed,
                status: status)
        }
    }

    /// Applies the turn to the live project, unless the result cannot run:
    /// a folder without a usable page is never committed.
    func committing(into project: MiniAppProject?) -> AgentCommitResult {
        guard !isEmpty else {
            return AgentCommitResult(project: project, conflicts: [])
        }
        let merged = merged(into: project)
        return AgentCommitResult(
            project: merged.project?.isRunnable == true ? merged.project : nil,
            conflicts: merged.conflicts)
    }

    /// Paths edited by the person in the meantime are skipped and reported as
    /// conflicts; every other file, including untouched edits, is preserved.
    func merged(into project: MiniAppProject?) -> AgentCommitResult {
        var byPath: [String: MiniAppFile] = [:]
        for file in project?.files ?? [] {
            byPath[file.path] = file
        }

        var conflicts: [String] = []
        for path in changed.keys.sorted() {
            guard byPath[path]?.content == baseline[path] || byPath[path]?.content == changed[path],
                let file = MiniAppFile(path: path, content: changed[path] ?? "")
            else {
                conflicts.append(path)
                continue
            }
            byPath[path] = file
        }
        for path in deleted.sorted() {
            guard let current = byPath[path]?.content else { continue }
            guard current == baseline[path] else {
                conflicts.append(path)
                continue
            }
            byPath[path] = nil
        }
        return AgentCommitResult(
            project: byPath.isEmpty ? nil : MiniAppProject(files: Array(byPath.values)),
            conflicts: conflicts)
    }
}
