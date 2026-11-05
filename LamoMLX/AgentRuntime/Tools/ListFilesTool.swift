import Foundation
import MLXLMCommon

nonisolated enum ListFilesTool {
    struct Input: Codable, Sendable {
        let glob: String?
    }

    static let definition = Tool<Input, String>(
        name: AgentFileToolName.listFiles.rawValue,
        description:
            "List files in the project folder with line counts and sizes. "
            + "Optionally filter by a glob such as **/*.js or *.css. "
            + "Call this when you do not know which files exist.",
        parameters: [
            .optional(
                "glob", type: .string,
                description:
                    "Optional glob filter. * matches within a path component, "
                    + "** matches across folders, ? matches one character.")
        ],
        handler: { _ in "" }
    )

    static func perform(
        _ call: ToolCall,
        context: AgentRunContext
    ) -> AgentToolOutcome {
        let glob = ToolSupport.stringArgument(for: call, key: "glob")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = context.manifest(glob: glob.isEmpty ? nil : glob)

        guard !entries.isEmpty else {
            let text =
                glob.isEmpty
                ? "The project folder is empty. Create index.html first."
                : "No files match \"\(ToolSupport.shortened(glob, limit: 80))\". "
                    + "Call list_files without a glob to see all files."
            return output(
                text,
                detail: glob.isEmpty ? "project" : glob,
                context: context)
        }

        let lines =
            ["[FILES · \(entries.count)]"]
            + entries.map(\.manifestLine)
            + ["[END FILES]"]
        return output(
            lines.joined(separator: "\n"),
            detail: glob.isEmpty ? "project" : glob,
            context: context)
    }

    private static func output(
        _ text: String,
        detail: String,
        context: AgentRunContext
    ) -> AgentToolOutcome {
        guard context.consumeOutput(text.count) else {
            return .stop(.outputLimitReached)
        }
        return AgentToolOutcome(
            text: text,
            detailSuffix: ToolSupport.shortened(detail, limit: 110))
    }
}
