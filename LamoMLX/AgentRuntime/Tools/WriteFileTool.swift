import Foundation
import MLXLMCommon

nonisolated enum WriteFileTool {
    struct Input: Codable, Sendable {
        let path: String
        let content: String
    }

    static let definition = Tool<Input, String>(
        name: AgentFileToolName.writeFile.rawValue,
        description:
            "Create a file or replace its entire contents. Prefer patch_file "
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

    static func perform(
        _ call: ToolCall,
        context: AgentRunContext
    ) throws -> AgentToolOutcome {
        let requestedPath = ToolSupport.stringArgument(for: call, key: "path")
        let content = ToolSupport.stringArgument(for: call, key: "content")
        let outcome = try context.write(requestedPath, content: content)
        let path = AgentWorkspace.validatedPath(requestedPath) ?? requestedPath

        let text: String
        switch outcome {
        case .changed:
            text =
                "Wrote \(path) · \(AgentFileEntry.lineCount(in: content)) lines · "
                + AgentFileEntry.humanSize(content.utf8.count) + "."
        case .unchanged(let notice):
            text = notice.message
        }

        guard context.consumeOutput(text.count) else {
            return .stop(.outputLimitReached)
        }
        return AgentToolOutcome(text: text, detailSuffix: path)
    }
}
