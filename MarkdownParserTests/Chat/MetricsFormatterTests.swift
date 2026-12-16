import Foundation
import Testing

@testable import LamoMLX

struct MetricsFormatterTests {
    private let locale = Locale(identifier: "ru_RU")

    @Test func energyCoversZeroSubMillijouleAndJouleRanges() {
        #expect(MetricsFormatter.energy(nil, locale: locale) == "—")
        #expect(MetricsFormatter.energy(.nan, locale: locale) == "—")
        #expect(MetricsFormatter.energy(-1, locale: locale) == "—")
        #expect(MetricsFormatter.energy(0, locale: locale) == "0 мДж")
        #expect(MetricsFormatter.energy(0.0005, locale: locale) == "<1 мДж")
        #expect(MetricsFormatter.energy(0.5, locale: locale) == "500 мДж")
        #expect(MetricsFormatter.energy(9.99, locale: locale) == "9,99 Дж")
        #expect(MetricsFormatter.energy(10, locale: locale) == "10,0 Дж")
    }

    @Test func batteryDeltaUsesHalfPointThreshold() {
        #expect(MetricsFormatter.batteryDelta(nil, locale: locale) == "—")
        #expect(MetricsFormatter.batteryDelta(.infinity, locale: locale) == "—")
        #expect(MetricsFormatter.batteryDelta(0.4, locale: locale) == "без изменений")
        #expect(MetricsFormatter.batteryDelta(-0.4, locale: locale) == "без изменений")
        #expect(MetricsFormatter.batteryDelta(0.5, locale: locale) == "+0,5%")
        #expect(MetricsFormatter.batteryDelta(-0.5, locale: locale) == "−0,5%")
    }

    @Test func sizeDistinguishesUnknownFromZero() {
        #expect(MetricsFormatter.bytes(nil, locale: locale) == "—")
        #expect(MetricsFormatter.bytes(0, locale: locale) != "—")
        #expect(
            MetricsFormatter.bytes(-1024, locale: locale)
                == MetricsFormatter.bytes(0, locale: locale)
        )
        #expect(MetricsFormatter.bytes(1024, locale: locale) != "—")
    }

    @Test func contextFractionIsClamped() {
        #expect(MetricsFormatter.contextFraction(tokens: 4096, limit: 8192) == 0.5)
        #expect(MetricsFormatter.contextFraction(tokens: 9000, limit: 8192) == 1)
        #expect(MetricsFormatter.contextFraction(tokens: -10, limit: 8192) == 0)
        #expect(MetricsFormatter.contextFraction(tokens: 10, limit: 0) == 1)
    }

    @Test func shareIsClampedForMemoryAndCacheBars() {
        #expect(MetricsFormatter.share(50, of: 100) == 0.5)
        #expect(MetricsFormatter.share(150, of: 100) == 1)
        #expect(MetricsFormatter.share(-10, of: 100) == 0)
        #expect(MetricsFormatter.share(10, of: 0) == 1)
    }

    @Test func layersUseRussianPluralForms() {
        #expect(MetricsFormatter.layers(1) == "1 слой")
        #expect(MetricsFormatter.layers(2) == "2 слоя")
        #expect(MetricsFormatter.layers(5) == "5 слоёв")
        #expect(MetricsFormatter.layers(11) == "11 слоёв")
        #expect(MetricsFormatter.layers(21) == "21 слой")
        #expect(MetricsFormatter.layers(22) == "22 слоя")
        #expect(MetricsFormatter.layers(25) == "25 слоёв")
    }

    @Test func speedIsDashWithoutData() {
        #expect(MetricsFormatter.speed(nil, locale: locale) == "—")
        #expect(MetricsFormatter.speed(.nan, locale: locale) == "—")
        #expect(MetricsFormatter.speed(42.04, locale: locale) == "42,0")
    }

    @Test func lastAnswerIgnoresTrailingUserMessage() {
        let messages = [
            ChatMessage(role: .user, text: "Вопрос"),
            ChatMessage(
                role: .assistant,
                text: "Ответ",
                tokensPerSecond: 40,
                generatedTokens: 12
            ),
            ChatMessage(role: .user, text: "Ещё вопрос"),
        ]

        let stats = ConversationStats(
            messages: messages,
            systemPrompt: nil,
            contextLimit: 8192
        )

        #expect(stats.messageCount == 3)
        #expect(stats.lastAnswerTokens == 12)
        #expect(stats.lastAnswerTokensAreExact)
        #expect(stats.lastAnswerSpeed == 40)
    }

    @Test func contextEstimateCountsVisibleTextOnly() {
        let messages = [
            ChatMessage(role: .user, text: String(repeating: "a", count: 400)),
            ChatMessage(
                role: .assistant,
                text: "answer",
                reasoning: String(repeating: "r", count: 400),
                generatedTokens: 3
            ),
        ]

        let stats = ConversationStats(
            messages: messages,
            systemPrompt: String(repeating: "b", count: 400),
            contextLimit: 100
        )

        #expect(stats.characterCount == 406)
        #expect(stats.promptCharacterCount == 400)
        // 400 bytes of prompt + 400 bytes of user text + 6 bytes of answer.
        #expect(stats.estimatedContextTokens == 806 / 4)
        #expect(stats.promptTokens == 100)
        #expect(stats.userTokens == 100)
        #expect(stats.assistantTokens == 1)
        #expect(stats.generatedTokens == 3)
        #expect(stats.contextFraction == 1)
        #expect(stats.pressure == .critical)
        #expect(stats.remainingContextTokens == 0)
        #expect(stats.averageSpeed == nil)
    }

    @Test func statsAggregateAverageSpeedAndToolCalls() {
        let activity = ToolActivity(
            id: UUID(),
            name: AgentToolName.webSearch.rawValue,
            detail: "test",
            state: .finished
        )
        let stats = ConversationStats(
            messages: [
                ChatMessage(
                    role: .assistant,
                    text: "first",
                    tokensPerSecond: 20,
                    generatedTokens: 10,
                    toolActivities: [activity]
                ),
                ChatMessage(role: .user, text: "question"),
                ChatMessage(
                    role: .assistant,
                    text: "second",
                    tokensPerSecond: 40,
                    generatedTokens: 20
                ),
            ],
            systemPrompt: nil,
            contextLimit: 1000
        )

        #expect(stats.averageSpeed == 30)
        #expect(stats.toolCallCount == 1)
        #expect(
            stats.remainingContextTokens
                == 1000 - stats.estimatedContextTokens
        )
    }

    @Test func streamingAppendKeepsCachedLengths() {
        var message = ChatMessage(role: .assistant, text: "a")
        message.appendText("бв")

        #expect(message.text == "aбв")
        #expect(message.textCharacterCount == 3)
        #expect(message.textUTF8Count == 5)
    }

    @Test func lastAnswerReportsToolUse() {
        let activity = ToolActivity(
            id: UUID(),
            name: AgentToolName.webSearch.rawValue,
            detail: "test",
            state: .finished
        )
        let stats = ConversationStats(
            messages: [
                ChatMessage(
                    role: .assistant,
                    text: "Ответ",
                    generatedTokens: 1,
                    toolActivities: [activity]
                )
            ],
            systemPrompt: nil,
            contextLimit: 8192
        )

        #expect(stats.lastAnswerUsedTools)
        #expect(stats.toolCallCount == 1)
    }
}
