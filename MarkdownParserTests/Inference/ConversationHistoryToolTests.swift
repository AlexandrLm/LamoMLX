import Foundation
import MLXLMCommon
import Testing

@testable import LamoMLX

struct ConversationHistoryToolTests {
    @Test func missingProviderExplainsMemoryIsOff() async {
        let outcome = await ConversationHistoryTool.outcome(
            for: "проект", using: nil)
        #expect(outcome.hitCount == 0)
        #expect(outcome.text.localizedCaseInsensitiveContains("memory"))
    }

    @Test func shortQueryDoesNotCallTheProvider() async {
        let recorder = HistoryQueryRecorder()
        let outcome = await ConversationHistoryTool.outcome(
            for: "  ", using: { query in
                await recorder.record(query)
                return []
            })
        #expect(outcome.hitCount == 0)
        #expect(await recorder.queries.isEmpty)
    }

    @Test func queryIsTrimmedBeforeSearching() async {
        let recorder = HistoryQueryRecorder()
        _ = await ConversationHistoryTool.outcome(
            for: "  инференс \n локально ", using: { query in
                await recorder.record(query)
                return []
            })
        #expect(await recorder.queries == ["инференс локально"])
    }

    @Test func emptyResultIsExplicit() async {
        let outcome = await ConversationHistoryTool.outcome(
            for: "единорог", using: { _ in [] })
        #expect(outcome.hitCount == 0)
        #expect(outcome.text.contains("No past conversations"))
    }

    @Test func formatIncludesCitableMetadata() {
        let text = ConversationHistoryTool.format(
            [
                ConversationHistorySnippet(
                    conversationID: UUID(),
                    title: "Настройка MLX",
                    date: Date(timeIntervalSince1970: 1_760_000_000),
                    text: "Пользователь: запускаем LFM3 локально.")
            ],
            query: "инференс"
        )
        #expect(text.contains("Настройка MLX"))
        #expect(text.contains("Пользователь: запускаем LFM3 локально."))
        #expect(text.contains("2025"))
    }

    @Test func dispatcherRoutesToTheHistoryProvider() async throws {
        let call = ToolCall(
            function: .init(
                name: AgentToolName.queryOwnHistory.rawValue,
                arguments: ["query": "инференс"]))
        let result = try await AgentTools.execute(
            call,
            configuration: .defaults,
            context: AgentToolContext(historySearch: { _ in
                [
                    ConversationHistorySnippet(
                        conversationID: UUID(),
                        title: "MLX",
                        date: Date(timeIntervalSince1970: 1_760_000_000),
                        text: "Пользователь: локальный inference.")
                ]
            }))
        #expect(result.detailSuffix == "1 фрагм.")
        #expect(result.text.contains("MLX"))
        #expect(result.trust == .externalData)
        #expect(result.promptText.contains("EXTERNAL DATA"))
    }
}

private actor HistoryQueryRecorder {
    private(set) var queries: [String] = []

    func record(_ query: String) {
        queries.append(query)
    }
}
