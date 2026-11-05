import Foundation
import MLXLMCommon

/// Proposes a long-term memory change. The tool never writes directly: the
/// provider parks the request and the existing memory dialogs ask the user to
/// confirm before anything is saved or deleted.
nonisolated enum MemoryWriteTool {
    struct Input: Codable, Sendable {
        let action: String
        let text: String?
        let query: String?
    }

    static let definition = Tool<Input, String>(
        name: AgentToolName.memoryWrite.rawValue,
        description:
            "Propose saving or forgetting a long-term memory fact. Use only on an explicit "
            + "user request. The app always asks for confirmation; never claim the change "
            + "happened before the user confirms it.",
        parameters: [
            .required(
                "action", type: .string,
                description:
                    "remember to save a fact; forget to find memories for deletion."),
            .optional(
                "text", type: .string,
                description: "Fact to save. Required for action=remember."),
            .optional(
                "query", type: .string,
                description: "What to forget. Required for action=forget."),
        ],
        handler: { input in
            await text(for: input, provider: nil)
        }
    )

    static func execute(
        _ call: ToolCall,
        provider: MemoryWriteProvider?
    ) async throws -> String {
        let tool = Tool<Input, String>(schema: definition.schema) { input in
            await text(for: input, provider: provider)
        }
        return try await call.execute(with: tool)
    }

    static func text(
        for input: Input,
        provider: MemoryWriteProvider?
    ) async -> String {
        let action = input.action
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch action {
        case "remember":
            let value = (input.text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.count >= 2 else {
                return "A fact text is required to save."
            }
            guard let provider else { return unavailableMessage }

            switch await provider(.remember(text: value)) {
            case .proposalPending:
                return "The save proposal is shown to the user. "
                    + "Do not claim it was saved until the user confirms."
            case .rejected(let reason):
                return reason
            case .unavailable:
                return unavailableMessage
            case .forgetPending, .notFound:
                return "Could not propose a save."
            }

        case "forget":
            let query = (input.query ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard query.count >= 2 else {
                return "A query is required to forget: what exactly should be removed."
            }
            guard let provider else { return unavailableMessage }

            switch await provider(.forget(query: query)) {
            case .forgetPending(let count):
                return "Found \(count) memories and showed a deletion confirmation. "
                    + "Do not claim they were deleted until the user confirms."
            case .notFound:
                return "No matching memories found."
            case .rejected(let reason):
                return reason
            case .unavailable:
                return unavailableMessage
            case .proposalPending:
                return "Could not propose a deletion."
            }

        default:
            return "Unknown action. Use remember or forget."
        }
    }

    static func detail(for call: ToolCall) -> String {
        let action = ToolSupport.stringArgument(for: call, key: "action").lowercased()
        let value = action == "forget"
            ? ToolSupport.stringArgument(for: call, key: "query")
            : ToolSupport.stringArgument(for: call, key: "text")
        let shortened = ToolSupport.shortened(value, limit: 110)
        return shortened.isEmpty ? action : shortened
    }

    private static let unavailableMessage =
        "Memory is off or unavailable. Nothing was changed."
}
