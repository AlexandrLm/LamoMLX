import Foundation
import Testing

@testable import LamoMLX

struct AnswerMeterTests {
    private func info(
        tokens: Int = 100, seconds: Double = 2, prompt: Int = 200, cached: Int = 800,
        reading: Double = 0.5, draft: DraftStatistics? = nil
    ) -> InferenceEvent {
        .info(
            InferenceInfo(
                tokensPerSecond: Double(tokens) / seconds, generatedTokens: tokens,
                stopReason: .stop, promptTokens: prompt, cachedPromptTokens: cached,
                promptSeconds: reading, generationSeconds: seconds, draft: draft))
    }

    private func tool(_ state: ToolActivity.State, id: UUID) -> InferenceEvent {
        .tool(ToolActivity(id: id, name: "web_search", detail: "", state: state))
    }

    @Test func aPlainAnswerIsSplitIntoPhases() throws {
        var meter = AnswerMeter(modelID: "model", startedAt: 10)
        meter.observe(.reasoning("Думаю"), at: 10.6)
        meter.observe(.reasoning(" ещё"), at: 11)
        meter.observe(.text("Ответ"), at: 11.4)
        meter.observe(.text(" готов"), at: 12.4)
        meter.observe(info(), at: 12.6)
        let metrics = meter.reading(at: 12.7)

        #expect(metrics.modelID == "model")
        #expect(!metrics.isEstimated)
        #expect(metrics.steps == 1)
        #expect(metrics.generatedTokens == 100)
        #expect(metrics.tokensPerSecond == 50)
        #expect(abs(try #require(metrics.firstOutputSeconds) - 0.6) < 0.001)
        #expect(abs(metrics.seconds(in: .reading) - 0.5) < 0.001)
        #expect(abs(metrics.seconds(in: .reasoning) - 0.8) < 0.001)
        #expect(abs(metrics.seconds(in: .writing) - 1.2) < 0.001)
        #expect(abs(metrics.seconds(in: .other) - 0.2) < 0.001)
        #expect(metrics.cachedShare == 0.8)
        #expect(metrics.promptTokensPerSecond == 400)
    }

    /// The speed used to be that of the last step alone.
    @Test func everyStepOfATurnWithToolsCounts() {
        let call = UUID()
        var meter = AnswerMeter(modelID: "model", startedAt: 0)
        meter.observe(info(tokens: 30, seconds: 1), at: 1.5)
        meter.observe(tool(.running, id: call), at: 1.5)
        meter.observe(tool(.finished, id: call), at: 4.5)
        meter.observe(.text("Нашёл"), at: 5)
        meter.observe(info(tokens: 90, seconds: 2), at: 7)
        let metrics = meter.reading(at: 7)

        #expect(metrics.steps == 2)
        #expect(metrics.generatedTokens == 120)
        #expect(metrics.tokensPerSecond == 40)
        #expect(metrics.promptTokens == 400)
        #expect(metrics.firstOutputSeconds == 1.5)
        #expect(abs(metrics.seconds(in: .other) - 3) < 0.001)
    }

    @Test func aStoppedAnswerIsCountedByItsText() {
        var meter = AnswerMeter(modelID: "model", startedAt: 0, tokensPerCharacter: 0.25)
        meter.observe(.text(String(repeating: "а", count: 200)), at: 1)
        meter.observe(.text(String(repeating: "а", count: 200)), at: 3)
        let metrics = meter.reading(at: 3.5)

        #expect(metrics.isEstimated)
        #expect(metrics.generatedTokens == 100)
        #expect(metrics.tokensPerSecond == 50)
        #expect(metrics.promptSeconds == 1)
        #expect(metrics.totalSeconds == 3.5)
    }

    @Test func aGenerationCutByTheAgentIsNotLost() {
        var meter = AnswerMeter(modelID: "model", startedAt: 0, tokensPerCharacter: 0.5)
        meter.observe(.text("0123456789"), at: 1)
        meter.observe(.text("0123456789"), at: 2)
        meter.observe(.restartText, at: 2)
        meter.observe(info(tokens: 40, seconds: 1), at: 4)
        let metrics = meter.reading(at: 4)

        #expect(metrics.steps == 2)
        #expect(metrics.generatedTokens == 50)
        #expect(metrics.isEstimated)
    }

    /// The end of a filter or an answer shown again is not a generation.
    @Test func textInOnePieceAfterTheReportAddsNothing() {
        var meter = AnswerMeter(modelID: "model", startedAt: 0)
        meter.observe(info(), at: 3)
        meter.observe(.restartText, at: 3)
        meter.observe(.text("Готово"), at: 3)
        let metrics = meter.reading(at: 3.1)

        #expect(metrics.generatedTokens == 100)
        #expect(!metrics.isEstimated)
    }

    @Test func readingShowsBeforeTheFirstWord() {
        let call = UUID()
        var meter = AnswerMeter(modelID: "model", startedAt: 0)
        #expect(meter.reading(at: 2).seconds(in: .reading) == 2)
        #expect(meter.reading(at: 2).firstOutputSeconds == nil)

        meter.observe(tool(.running, id: call), at: 2)
        #expect(meter.reading(at: 5).seconds(in: .other) == 5)
        meter.observe(tool(.finished, id: call), at: 5)
        #expect(meter.reading(at: 6).seconds(in: .reading) == 1)
    }

    @Test func anAnswerThatWasContinuedAddsUp() {
        let first = AnswerMetrics.sample(speed: 40, tokens: 80, modelID: "model")
        let second = AnswerMetrics.sample(speed: 20, tokens: 20, modelID: "model")
        let sum = first.continued(by: second)

        #expect(sum.generatedTokens == 100)
        #expect(sum.generationSeconds == 3)
        #expect(sum.firstOutputSeconds == first.firstOutputSeconds)
        #expect(sum.totalSeconds == first.totalSeconds + second.totalSeconds)
        // An old answer knows its tokens and not its time.
        #expect(AnswerMetrics(generatedTokens: 500).continued(by: second) == second)
    }

    @Test func draftsAreAveragedOverTheWholeAnswer() {
        var metrics = AnswerMetrics()
        #expect(metrics.draftTokensPerPass == nil)
        for (passes, tokens) in [(10, 20), (10, 40)] {
            var info = InferenceInfo(tokensPerSecond: 1, generatedTokens: tokens, stopReason: .stop)
            info.draft = DraftStatistics(
                passes: passes, tokens: tokens, draftedTokens: 0, acceptedTokens: 0)
            metrics.add(info)
        }
        #expect(metrics.draftTokensPerPass == 3)
    }

    @Test func theLengthOfATokenIsLearnedFromTheChat() {
        let text = String(repeating: "а", count: 400)
        let exact = ChatMessage(
            role: .assistant, text: text, metrics: .sample(speed: 40, tokens: 160, modelID: "a"))
        var stopped = exact
        stopped.metrics?.isEstimated = true

        #expect(AnswerMeter.tokensPerCharacter(in: [exact], modelID: "a") == 0.4)
        #expect(
            AnswerMeter.tokensPerCharacter(in: [exact], modelID: "b")
                == AnswerMeter.typicalTokensPerCharacter)
        #expect(
            AnswerMeter.tokensPerCharacter(in: [stopped], modelID: "a")
                == AnswerMeter.typicalTokensPerCharacter)
    }

    @Test func missingNumbersDoNotBreakAChat() throws {
        let metrics = try JSONDecoder().decode(
            AnswerMetrics.self, from: Data(#"{"modelID":"a","generatedTokens":7}"#.utf8))
        #expect(metrics == AnswerMetrics(modelID: "a", generatedTokens: 7))

        let full = AnswerMetrics.sample(speed: 40, modelID: "a", reasoning: 1)
        #expect(
            try JSONDecoder().decode(AnswerMetrics.self, from: JSONEncoder().encode(full)) == full)
    }
}

struct ConversationStatsTests {
    @Test func addsUpTheAnswersOfAChat() {
        let activity = ToolActivity(
            id: UUID(), name: AgentToolName.webSearch.rawValue, detail: "", state: .finished)
        let last = AnswerMetrics.sample(speed: 40, tokens: 20)
        let stats = ConversationStats(messages: [
            ChatMessage(role: .user, text: "Вопрос"),
            ChatMessage(
                role: .assistant, text: "Раз", metrics: .sample(speed: 20, tokens: 10),
                toolActivities: [activity]),
            ChatMessage(role: .assistant, text: "Два", stopReason: .length, metrics: last),
            ChatMessage(role: .user, text: "Ещё вопрос"),
        ])

        #expect(stats.messageCount == 4)
        #expect(stats.generatedTokens == 30)
        #expect(stats.averageSpeed == 30)
        #expect(stats.recentSpeeds == [20, 40])
        #expect(stats.toolCallCount == 1)
        #expect(stats.lastAnswer == last)
        #expect(stats.lastStopReason == .length)
    }

    @Test func answersWithoutNumbersAreNotZeros() {
        let stats = ConversationStats(messages: [
            ChatMessage(role: .assistant, text: "Старый", metrics: AnswerMetrics(generatedTokens: 5)),
            ChatMessage(role: .assistant, text: "Без данных"),
        ])
        #expect(stats.averageSpeed == nil)
        #expect(stats.recentSpeeds.isEmpty)
        #expect(stats.generatedTokens == 5)
    }
}

struct ModelSpeedTests {
    private func chat(_ metrics: [AnswerMetrics], daysAgo: Double = 0) -> StoredConversation {
        StoredConversation(
            title: "Чат", updatedAt: Date(timeIntervalSinceReferenceDate: -daysAgo * 86_400),
            messages: metrics.map {
                StoredChatMessage(role: "assistant", text: "Ответ", reasoning: "", metrics: $0)
            })
    }

    @Test func modelsAreComparedByMedians() {
        let speeds = ModelSpeed.measured(in: [
            chat([20, 22, 90].map { .sample(speed: $0, modelID: "slow") }),
            chat([40].map { .sample(speed: $0, modelID: "fast") }),
        ])
        #expect(speeds.map(\.id) == ["fast", "slow"])
        #expect(speeds.last?.tokensPerSecond == 22)
        #expect(speeds.last?.answers == 3)
        #expect(speeds.last?.firstOutputSeconds == 0.5)
    }

    @Test func onlyRecentExactAnswersOfSomeLengthCount() {
        var stopped = AnswerMetrics.sample(speed: 5, modelID: "a")
        stopped.isEstimated = true
        let speeds = ModelSpeed.measured(in: [
            chat(Array(repeating: .sample(speed: 10, modelID: "a"), count: 30), daysAgo: 9),
            chat(Array(repeating: .sample(speed: 50, modelID: "a"), count: 15)),
            chat([stopped, .sample(speed: 5, tokens: 3, modelID: "a"), .sample(speed: 5)]),
        ])
        #expect(speeds.count == 1)
        #expect(speeds.first?.tokensPerSecond == 50)
        #expect(speeds.first?.answers == ModelSpeed.sampleSize)
    }
}

struct ContextUsageTests {
    private func usage() -> ContextUsage {
        var usage = ContextUsage(limit: 1_000)
        usage[.instructions] = 100
        usage[.questions] = 100
        usage[.answers] = 200
        usage.turns = 2
        return usage
    }

    @Test func layersAddUp() {
        #expect(usage().used == 400)
        #expect(usage().free == 600)
        #expect(usage().fraction == 0.4)
        #expect(usage().share(of: .answers) == 0.2)
    }

    @Test func theCountOfTheEngineWins() {
        let fitted = usage().fitted(to: 303, usedTools: false)
        #expect(fitted.used == 303)
        #expect(fitted.isMeasured)
        #expect(fitted[.tools] == 0)
        #expect(fitted[.instructions] == 76)
    }

    /// What a tool returned is in the window and nowhere in the chat.
    @Test func aSurplusAfterToolsBelongsToThem() {
        let fitted = usage().fitted(to: 900, usedTools: true)
        #expect(fitted[.tools] == 500)
        #expect(fitted[.questions] == 100)
        #expect(fitted.used == 900)
    }

    @Test func itSaysHowManyAnswersFit() {
        // 850 tokens before the chat retells its beginning, 150 per question.
        #expect(usage().answersLeft == 3)
        #expect(ContextUsage(limit: 1_000).answersLeft == nil)
        #expect(usage().fitted(to: 990, usedTools: false).answersLeft == 0)
    }

    @Test func anOverfullWindowDrawsAsFull() {
        var usage = usage()
        usage[.files] = 1_600
        #expect(usage.fraction == 1)
        #expect(usage.free == 0)
        let shares = ContextUsage.Layer.allCases.map(usage.share)
        #expect(abs(shares.reduce(0, +) - 1) < 1e-9)
    }
}
