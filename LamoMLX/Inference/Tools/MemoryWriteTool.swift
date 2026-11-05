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
            "Предложить сохранить или забыть факт в долговременной памяти. "
            + "Используй только по явной просьбе пользователя («запомни», «забудь»). "
            + "Приложение всегда показывает подтверждение; не утверждай, что факт "
            + "сохранён или удалён, пока пользователь его не подтвердил.",
        parameters: [
            .required(
                "action", type: .string,
                description:
                    "remember — сохранить факт; forget — найти воспоминания для удаления."),
            .optional(
                "text", type: .string,
                description: "Факт для сохранения. Обязателен для action=remember."),
            .optional(
                "query", type: .string,
                description: "Что забыть. Обязателен для action=forget."),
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
                return "Для сохранения нужен текст факта."
            }
            guard let provider else { return unavailableMessage }

            switch await provider(.remember(text: value)) {
            case .proposalPending:
                return "Предложение сохранения показано пользователю. "
                    + "Не утверждай, что факт сохранён, пока пользователь не подтвердит."
            case .rejected(let reason):
                return reason
            case .unavailable:
                return unavailableMessage
            case .forgetPending, .notFound:
                return "Не удалось предложить сохранение."
            }

        case "forget":
            let query = (input.query ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard query.count >= 2 else {
                return "Для удаления нужен запрос: что именно забыть."
            }
            guard let provider else { return unavailableMessage }

            switch await provider(.forget(query: query)) {
            case .forgetPending(let count):
                return "Нашёл \(count) воспоминаний и показал подтверждение удаления. "
                    + "Не утверждай, что они удалены, пока пользователь не подтвердит."
            case .notFound:
                return "В памяти ничего не нашлось по этому запросу."
            case .rejected(let reason):
                return reason
            case .unavailable:
                return unavailableMessage
            case .proposalPending:
                return "Не удалось предложить удаление."
            }

        default:
            return "Неизвестное действие. Используй remember или forget."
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
        "Память выключена или недоступна. Ничего не изменено."
}
