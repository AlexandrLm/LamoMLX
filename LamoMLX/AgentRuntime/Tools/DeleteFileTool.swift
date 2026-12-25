import Foundation
import MLXLMCommon

nonisolated enum DeleteFileTool {
    struct Input: Codable, Sendable {
        let path: String
    }

    static let definition = Tool<Input, String>(
        name: AgentFileToolName.deleteFile.rawValue,
        description:
            "Delete one file the app no longer needs. "
            + "Remove the tags that load it as well.",
        parameters: [
            .required(
                "path", type: .string,
                description: "Relative path inside the project, such as old.js.")
        ],
        handler: { _ in "" }
    )

    static func perform(
        _ call: ToolCall,
        context: AgentRunContext
    ) throws -> AgentToolOutcome {
        let path = try context.delete(AgentToolArguments(call: call).required("path"))
        return AgentToolOutcome(text: "Deleted \(path).", detailSuffix: path)
    }
}
