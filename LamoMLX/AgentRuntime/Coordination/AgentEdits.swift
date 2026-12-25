import Foundation

/// Edits of a turn that never finished. They are complete files, but maybe not
/// the complete task, so the person decides: apply, continue or discard.
nonisolated struct AgentPendingEdits: Codable, Equatable, Sendable {
    nonisolated enum Reason: String, Codable, Sendable {
        /// Stopped by the person or by the app going to the background.
        case stopped
        case failed
        /// The app does not work yet: no page, or an error the agent left.
        case broken
    }

    let messageID: UUID
    let reason: Reason
    let result: AgentRunResult

    var changes: [AgentFileChange] { result.changes() }
}

/// The last applied turn, which can be taken back. Saved with the chat.
nonisolated struct AgentProjectUndo: Codable, Equatable, Sendable {
    let messageID: UUID
    let result: AgentRunResult
    /// The answer that creates the first page also switches the chat to code.
    let previousMode: AgentMode
}

nonisolated extension AgentRunResult {
    /// The turn that takes this one back. Its baseline is what this turn left
    /// behind, so a file edited since then counts as a conflict and stays.
    var reversed: AgentRunResult {
        var restored: [String: String] = [:]
        for path in Array(changed.keys) + deleted {
            restored[path] = baseline[path]
        }
        return AgentRunResult(
            baseline: changed,
            changed: restored,
            deleted: Set(changed.keys).subtracting(baseline.keys))
    }

    /// Whether an answer shows code that `project` does not contain, as opposed
    /// to a quote from its files.
    static func printsNewCode(in text: String, for project: MiniAppProject) -> Bool {
        func lines(_ text: some StringProtocol) -> Set<String> {
            Set(
                text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { $0.count > 3 && !$0.hasPrefix("```") })
        }
        let blocks = text.components(separatedBy: "```").enumerated()
            .filter { !$0.offset.isMultiple(of: 2) }
            // The rest of the opening line names the language.
            .map { $0.element.drop { $0 != "\n" } }
        let known = project.files.reduce(into: Set()) { $0.formUnion(lines($1.content)) }
        return blocks.contains { !lines($0).isSubset(of: known) }
    }

    /// Files a model printed in its answer instead of calling `write_file`.
    ///
    /// - Parameter acceptsUnnamedPage: a whole page without a file name
    ///   replaces the entry page. Only for the agent: in a chat such a page
    ///   may be an example that has nothing to do with the project.
    @MainActor
    static func printed(
        in answer: String, for project: MiniAppProject?, acceptsUnnamedPage: Bool = false
    ) -> AgentRunResult? {
        guard answer.contains("```") else { return nil }
        var updated = MiniAppProject.updated(from: answer, existing: project)
        if acceptsUnnamedPage, updated == project, let project, let entry = project.entryHTML {
            let page = MarkdownParser.parse(answer).compactMap { block -> String? in
                guard case .code(let language, let code) = block.kind, block.filePath == nil,
                    MiniAppDocument.isRunnable(language: language, code: code),
                    code.range(of: "</html>", options: .caseInsensitive) != nil
                else { return nil }
                return code
            }.last
            if let file = page.flatMap({ MiniAppFile(path: entry.path, content: $0) }) {
                updated = project.merging([file])
            }
        }
        guard let updated, updated != project else { return nil }
        return AgentRunResult(baseline: contents(of: project), current: contents(of: updated))
    }

    private static func contents(of project: MiniAppProject?) -> [String: String] {
        Dictionary(
            (project?.files ?? []).map { ($0.path, $0.content) }, uniquingKeysWith: { $1 })
    }
}

/// What a code turn reads of the earlier conversation.
nonisolated enum AgentTranscript {
    /// Code blocks shorter than this stay: they are part of the explanation.
    private static let minLines = 8

    /// Whole files in old answers are stale the moment a file changes and take
    /// the room the agent needs for the real ones. The folder has the truth.
    static func condensed(_ message: ChatMessage) -> ChatMessage {
        guard message.role == .assistant else { return message }
        var text = withoutFiles(message.text)
        if text.isEmpty, !message.fileChanges.isEmpty {
            text = "Changed: " + message.fileChanges.map(\.path).joined(separator: ", ") + "."
        }
        guard text != message.text else { return message }
        return ChatMessage(
            id: message.id, role: message.role, text: text,
            toolActivities: message.toolActivities, attachments: message.attachments)
    }

    static func withoutFiles(_ text: String) -> String {
        guard text.contains("```") else { return text }
        var result: [Substring] = []
        var block: [Substring] = []
        var isOpen = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let isFence = line.drop(while: { $0 == " " }).hasPrefix("```")
            guard isOpen || isFence else {
                result.append(line)
                continue
            }
            block.append(line)
            guard isFence else { continue }
            if isOpen {
                result += block.count > minLines ? ["[code omitted: see the project files]"] : block
                block = []
            }
            isOpen.toggle()
        }
        if isOpen {
            result += block.count > minLines ? ["[code omitted: see the project files]"] : block
        }
        return result.joined(separator: "\n")
    }
}
