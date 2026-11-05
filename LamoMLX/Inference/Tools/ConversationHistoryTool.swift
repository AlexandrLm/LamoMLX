import Foundation
import MLXLMCommon

/// Searches the locally indexed excerpts of past conversations. The result is
/// data for the model: it is explicitly framed as untrusted content and never
/// carries the current chat.
nonisolated enum ConversationHistoryTool {
    struct Input: Codable, Sendable {
        let query: String
    }

    struct Outcome: Codable, Sendable, Equatable {
        let text: String
        let hitCount: Int
    }

    private static let maxHits = 4
    private static let maxQueryCharacters = 300

    static let definition = Tool<Input, String>(
        name: AgentToolName.queryOwnHistory.rawValue,
        description:
            "Найти, что пользователь обсуждал в прошлых чатах. "
            + "Возвращает короткие фрагменты с названием чата и датой. "
            + "Используй, когда пользователь просит вспомнить прошлый разговор, "
            + "ранее сказанное или решение из другого чата. "
            + "Не используй для текущего чата и для фактов, которые уже есть в памяти.",
        parameters: [
            .required(
                "query", type: .string,
                description:
                    "Тема, имя, термин или вопрос для поиска по прошлым диалогам.")
        ],
        handler: { input in
            await outcome(for: input.query, using: nil).text
        }
    )

    static func execute(
        _ call: ToolCall,
        search: ConversationHistorySearch?
    ) async throws -> Outcome {
        let tool = Tool<Input, Outcome>(schema: definition.schema) { input in
            await outcome(for: input.query, using: search)
        }
        return try await call.execute(with: tool)
    }

    static func outcome(
        for rawQuery: String,
        using search: ConversationHistorySearch?
    ) async -> Outcome {
        let query = cleaned(rawQuery)
        guard query.count >= 2 else {
            return Outcome(
                text: "Уточни запрос: нужно название темы, имя или вопрос.",
                hitCount: 0)
        }
        guard let search else {
            return Outcome(
                text: "Поиск по прошлым диалогам недоступен: память выключена.",
                hitCount: 0)
        }

        let hits = await search(query)
        guard !hits.isEmpty else {
            return Outcome(
                text: "В прошлых диалогах по запросу «\(query)» ничего не нашлось.",
                hitCount: 0)
        }
        return Outcome(
            text: format(hits, query: query),
            hitCount: min(hits.count, maxHits))
    }

    static func format(
        _ hits: [ConversationHistorySnippet],
        query: String
    ) -> String {
        var lines = [
            ConversationContextBuilder.header,
            "Найдено по запросу «\(ToolSupport.shortened(query, limit: 120))»:",
        ]

        for (index, hit) in hits.prefix(maxHits).enumerated() {
            let title = ToolSupport.shortened(
                hit.title.trimmingCharacters(in: .whitespacesAndNewlines),
                limit: 80)
            let date = hit.date.formatted(
                .dateTime.year().month(.twoDigits).day(.twoDigits))
            lines.append(
                "\(index + 1). «\(title.isEmpty ? "Без названия" : title)» — \(date)")
            let body = MemoryContextBuilder.sanitized(hit.text, maxTokens: 120)
            if !body.isEmpty { lines.append(body) }
        }

        lines.append(ConversationContextBuilder.footer)
        return lines.joined(separator: "\n")
    }

    private static func cleaned(_ raw: String) -> String {
        let collapsed = raw
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return String(collapsed.prefix(maxQueryCharacters))
    }
}
