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

    /// «Кнопка добавлена»: said without a call, it is not true.
    static func claimsChange(in answer: String) -> Bool {
        answer.lowercased().contains(
            #/добав(?:ил|лен)|обнов(?:ил|лен)|измен(?:ил|[её]н)|исправ(?:ил|лен)|удал(?:ил|[её]н)|сделал|сделан|готово|переименова|\b(?:added|updated|changed|fixed|removed|renamed|created|done)\b/#)
    }

    /// Files a model printed in its answer instead of calling `write_file`.
    ///
    /// - Parameter acceptsUnnamedPage: a whole page without a file name
    ///   replaces the entry page, or becomes one. Only for the agent: in a chat such a page
    ///   may be an example that has nothing to do with the project.
    @MainActor
    static func printed(
        in answer: String, for project: MiniAppProject?, acceptsUnnamedPage: Bool = false
    ) -> AgentRunResult? {
        guard answer.contains("```") else { return nil }
        var updated = MiniAppProject.updated(from: answer, existing: project)
        if acceptsUnnamedPage, updated == project {
            let path = project?.entryHTML?.path ?? "index.html"
            let page = MarkdownParser.parse(answer).compactMap { block -> String? in
                guard case .code(let language, let code) = block.kind, block.filePath == nil,
                    MiniAppDocument.isRunnable(language: language, code: code),
                    code.range(of: "</html>", options: .caseInsensitive) != nil
                else { return nil }
                return code
            }.last
            if let file = page.flatMap({ MiniAppFile(path: path, content: $0) }) {
                updated = project?.merging([file]) ?? MiniAppProject(files: [file])
            }
        }
        guard let updated, updated != project else { return nil }
        return AgentRunResult(baseline: contents(of: project), current: contents(of: updated))
    }

    /// A call of `write_file` written as text: `{"path": …, "content": …}`,
    /// alone or as the arguments of a named call.
    static func printedCall(in answer: String) -> (path: String, content: String)? {
        struct File: Decodable {
            let path: String
            let content: String
        }
        struct Call: Decodable {
            let arguments: File
        }
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"),
            start < end
        else { return nil }
        let data = Data(answer[start...end].utf8)
        let decoder = JSONDecoder()
        // Not JSON is the usual case here, not a failure.
        let file =
            (try? decoder.decode(File.self, from: data))
            ?? (try? decoder.decode(Call.self, from: data))?.arguments
        guard let file, MiniAppFile(path: file.path, content: file.content) != nil,
            !file.content.isEmpty
        else { return nil }
        return (file.path, file.content)
    }

    private static func contents(of project: MiniAppProject?) -> [String: String] {
        Dictionary(
            (project?.files ?? []).map { ($0.path, $0.content) }, uniquingKeysWith: { $1 })
    }
}

nonisolated extension AgentRunContext {
    /// Saves the files an answer shows in full. False when there are none, or
    /// when the model wrote over a file it has not seen.
    func adopt(printedIn answer: String) async -> Bool {
        let project = stagedProject
        var files = AgentRunResult.printedCall(in: answer).map { [$0.path: $0.content] }
        if files == nil {
            files = await AgentRunResult.printed(
                in: answer, for: project.files.isEmpty ? nil : project, acceptsUnnamedPage: true
            )?.changed
        }
        for (path, content) in files ?? [:] {
            do {
                _ = try write(path, content: content)
            } catch {
                return hasChanges
            }
        }
        return hasChanges
    }
}

/// What a code turn reads of the earlier conversation.
nonisolated enum AgentTranscript {
    /// Code blocks shorter than this stay: they are part of the explanation.
    private static let minLines = 8

    /// The conversation without the turns that changed files. Replayed, they
    /// would read as a request and the words «the button is added», with no
    /// call in between, and a small model does exactly that the next time.
    static func withoutDoneWork(_ transcript: [ChatMessage]) -> [ChatMessage] {
        let done = doneTurns(in: transcript)
        return transcript.indices.filter { !done.contains($0) }.map { condensed(transcript[$0]) }
    }

    /// The requests of those turns: the model still has to know about them.
    static func doneRequests(in transcript: [ChatMessage]) -> [String] {
        doneTurns(in: transcript).sorted().map { transcript[$0] }
            .filter { $0.role == .user && !$0.text.isEmpty }
            .map { $0.text.split(whereSeparator: \.isNewline).joined(separator: " ") }
    }

    private static func doneTurns(in transcript: [ChatMessage]) -> Set<Int> {
        var result: Set<Int> = []
        for (index, message) in transcript.enumerated()
        where message.role == .assistant && !message.fileChanges.isEmpty {
            result.insert(index)
            if index > 0, transcript[index - 1].role == .user { result.insert(index - 1) }
        }
        return result
    }

    /// Whole files in old answers are stale the moment a file changes and take
    /// the room the agent needs for the real ones. The folder has the truth.
    static func condensed(_ message: ChatMessage) -> ChatMessage {
        guard message.role == .assistant else { return message }
        let text = withoutFiles(message.text)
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
