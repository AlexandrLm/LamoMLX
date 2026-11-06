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
        let requestedPath = ToolSupport.stringArgument(for: call, key: "path")
        let old = ToolSupport.stringArgument(for: call, key: "old")
        let new = ToolSupport.stringArgument(for: call, key: "new")
        let outcome = try context.patch(
            requestedPath, old: old, new: new)
        let path = AgentWorkspace.validatedPath(requestedPath) ?? requestedPath

        let text: String
        switch outcome {
        case .changed:
            text = "Patched \(path)."
        case .unchanged(let notice):
            text = notice.message
        }

        guard context.consumeOutput(text.count) else {
            return .stop(.outputLimitReached)
        }
        return AgentToolOutcome(text: text, detailSuffix: path)
    }
}
