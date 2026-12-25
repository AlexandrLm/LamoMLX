import Foundation
import MLXLMCommon

nonisolated enum PatchFileTool {
    struct Input: Codable, Sendable {
        let path: String
        let old: String
        let new: String
    }

    static let definition = Tool<Input, String>(
        name: AgentFileToolName.patchFile.rawValue,
        description:
            "Replace one unique fragment in a file. The old text must appear "
            + "exactly once; include enough surrounding lines to make it unique. "
            + "Read the file first. Use an empty new string to delete the fragment.",
        parameters: [
            .required(
                "path", type: .string,
                description: "Relative path inside the project, such as app.js."),
            .required(
                "old", type: .string,
                description: "Exact existing text, including indentation."),
            .required(
                "new", type: .string,
                description: "Replacement text. Empty deletes the fragment."),
        ],
        handler: { _ in "" }
    )

    static func perform(
        _ call: ToolCall,
        context: AgentRunContext
    ) throws -> AgentToolOutcome {
        let arguments = AgentToolArguments(call: call)
        let old = try arguments.required("old")
        let new = try arguments.required("new")
        // Small models forget the name of the file; the text names it too.
        let requestedPath = try arguments.optional("path")
            ?? context.workspace.onlyFile(containing: old) ?? arguments.required("path")

        switch try context.patch(requestedPath, old: old, new: new) {
        case .changed:
            let path = context.resolvedPath(requestedPath) ?? requestedPath
            let content = context.snapshot()[path] ?? ""
            return .edited(path, text: "Patched \(path).", content: content)
        case .unchanged(let notice):
            return .stop(notice)
        }
    }

    /// A small model answers "not found" with the same call again. The real
    /// lines right in the answer give it something else to copy.
    static func mismatch(
        _ error: AgentRuntimeError, path: String, near line: Int?, context: AgentRunContext
    ) -> AgentToolOutcome {
        let lines = AgentFileEntry.lines(in: context.snapshot()[path] ?? "")
        let range =
            line.map { max(1, $0 - 4)...max(1, min(lines.count, $0 + 10)) }
            ?? (1...max(1, min(lines.count, 40)))
        guard !lines.isEmpty, line != nil || lines.count <= 40 else { return .failure(error) }

        let excerpt = ToolDataBoundary.neutralizeTemplateTokens(
            lines[(range.lowerBound - 1)..<range.upperBound].joined(separator: "\n"))
        guard excerpt.count <= 3_000, context.consumeOutput(excerpt.count) else {
            return .failure(error)
        }
        return AgentToolOutcome(
            text: error.message
                + "\n[LINES \(range.lowerBound)–\(range.upperBound) OF \(path)]\n\(excerpt)\n[END]",
            isError: true, failure: error.reason)
    }
}
