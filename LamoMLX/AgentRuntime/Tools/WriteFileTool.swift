import Foundation
import MLXLMCommon

nonisolated enum WriteFileTool {
    struct Input: Codable, Sendable {
        let path: String
        let content: String
    }

    static func definition(rewritingFiles: Bool) -> Tool<Input, String> {
        Tool<Input, String>(
            name: AgentFileToolName.writeFile.rawValue,
            description: rewritingFiles
                ? "Create a file or replace its entire contents."
                : "Create a file or replace its entire contents. Prefer patch_file "
                    + "for small changes. An existing file must be read in this turn "
                    + "before it can be overwritten.",
            parameters: [
                .required(
                    "path", type: .string,
                    description: "Relative path inside the project, such as js/app.js."),
                .required(
                    "content", type: .string,
                    description: "Complete UTF-8 text of the file."),
            ],
            handler: { _ in "" }
        )
    }

    static func perform(
        _ call: ToolCall,
        context: AgentRunContext
    ) throws -> AgentToolOutcome {
        let arguments = AgentToolArguments(call: call)
        let requestedPath = try arguments.required("path")
        let content = repaired(try arguments.required("content"))

        switch try context.write(requestedPath, content: content) {
        case .changed:
            let path = context.resolvedPath(requestedPath) ?? requestedPath
            let text =
                "Wrote \(path) · \(AgentFileEntry.lineCount(in: content)) lines · "
                + AgentFileEntry.humanSize(content.utf8.count) + "."
            return .edited(path, text: text, content: content)
        case .unchanged(let notice):
            return .stop(notice)
        }
    }

    /// A whole file on one line with literal `\n` in it was escaped twice. The
    /// marks around a file in the prompt are sometimes copied with it.
    static func repaired(_ content: String) -> String {
        let text = AgentPatchMatcher.unixLines(content)
            .replacing(#/^\s*\[FILE [^\]\n]*\]\n/#, with: "")
            .replacing(#/\n\[END(?: [^\]\n]*)?\]\s*$/#, with: "\n")
        guard !text.contains("\n"), text.components(separatedBy: "\\n").count > 3 else {
            return text
        }
        return AgentPatchMatcher.unescaped(text)
    }
}
