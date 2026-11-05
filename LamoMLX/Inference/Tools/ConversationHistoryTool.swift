import Foundation
import MLXLMCommon

/// Searches the locally indexed excerpts of past conversations. The result is
/// data for the model and never carries the current chat; the dispatcher wraps
/// it in a fresh `ToolDataBoundary` before it reaches the prompt.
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
            "Search what the user discussed in past chats. Returns short excerpts with "
            + "the chat title and date. Use when the user asks to recall an earlier "
            + "conversation or decision; not for the current chat or facts already in memory.",
        parameters: [
            .required(
                "query", type: .string,
                description:
                    "Topic, name, term or question to search past conversations.")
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
                text: "Clarify the query: provide a topic, name or question.",
                hitCount: 0)
        }
        guard let search else {
            return Outcome(
                text: "Past conversation search is unavailable: memory is off.",
                hitCount: 0)
        }

        let hits = await search(query)
        guard !hits.isEmpty else {
            return Outcome(
                text: "No past conversations found for \"\(query)\".",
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
            "Found for \"\(ToolSupport.shortened(query, limit: 120))\":",
        ]

        for (index, hit) in hits.prefix(maxHits).enumerated() {
            let title = ToolSupport.shortened(
                hit.title.trimmingCharacters(in: .whitespacesAndNewlines),
                limit: 80)
            let date = hit.date.formatted(
                .dateTime.year().month(.twoDigits).day(.twoDigits))
            lines.append(
                "\(index + 1). \"\(title.isEmpty ? "Untitled" : title)\" — \(date)")
            let body = MemoryContextBuilder.sanitized(hit.text, maxTokens: 120)
            if !body.isEmpty { lines.append(body) }
        }

        return lines.joined(separator: "\n")
    }

    private static func cleaned(_ raw: String) -> String {
        let collapsed = raw
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return String(collapsed.prefix(maxQueryCharacters))
    }
}
