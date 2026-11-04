import Foundation
import Testing

@testable import LamoMLX

struct BenchmarkScoringTests {
    @Test func numberAcceptsExplainedAnswer() {
        #expect(BenchmarkScoring.matches("3 + 4 − 2 = 5", check: .number(5)))
        #expect(BenchmarkScoring.matches("Ответ: 102", check: .number(102)))
    }

    @Test func numberRejectsWrongAnswer() {
        #expect(!BenchmarkScoring.matches("6", check: .number(5)))
        #expect(!BenchmarkScoring.matches("В задаче нет ответа", check: .number(5)))
    }

    @Test func containsIgnoresCaseAndPunctuation() {
        #expect(BenchmarkScoring.matches("Канберра.", check: .contains("канберра")))
        #expect(BenchmarkScoring.matches("НЕТ, не следует.", check: .contains("нет")))
    }

    @Test func allWordsRequiresEveryKeyword() {
        #expect(BenchmarkScoring.matches("The cat is sleeping.", check: .allWords(["cat", "sleep"])))
        #expect(!BenchmarkScoring.matches("The dog is sleeping.", check: .allWords(["cat", "sleep"])))
    }

    @Test func jsonAcceptsNumbersAndCodeFence() {
        let answer = """
            ```json
            {"name": "Иван", "age": 34}
            ```
            """
        #expect(
            BenchmarkScoring.matches(
                answer,
                check: .json(["name": "Иван", "age": "34"])
            )
        )
    }

    @Test func jsonRejectsMissingField() {
        #expect(
            !BenchmarkScoring.matches(
                #"{"name": "Иван"}"#,
                check: .json(["name": "Иван", "age": "34"])
            )
        )
    }

    @Test func jsonRejectsWrongValue() {
        #expect(
            !BenchmarkScoring.matches(
                #"{"name": "Пётр", "age": 34}"#,
                check: .json(["name": "Иван", "age": "34"])
            )
        )
    }
}

struct BenchmarkSuiteTests {
    @Test func idsAreUnique() {
        let ids = BenchmarkSuite.cases.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.count >= 8)
    }

    @Test func allCategoriesAreCovered() {
        let used = Set(BenchmarkSuite.cases.map(\.category))
        #expect(used == Set(BenchmarkCategory.allCases))
    }

    @Test func promptsAndChecksArePresent() {
        for testCase in BenchmarkSuite.cases {
            #expect(!testCase.title.isEmpty)
            #expect(!testCase.prompt.isEmpty)
            #expect(!testCase.check.expectedDescription.isEmpty)
        }
    }

    @Test func decodingSettingsAreDeterministic() {
        #expect(BenchmarkSuite.settings.temperature == 0)
        #expect(BenchmarkSuite.settings.topK == 1)
        #expect(BenchmarkSuite.settings.maxTokens == 256)
    }

    @Test @MainActor func runnerRecordsEveryCaseAndScore() async {
        let runner = BenchmarkRunner(engine: FakeBenchmarkEngine())
        runner.start(models: [.fourBit])

        for _ in 0..<200 {
            if runner.phase == .finished { break }
            try? await Task.sleep(for: .milliseconds(10))
        }

        #expect(runner.phase == .finished)
        guard let result = runner.results.first else {
            Issue.record("Expected one benchmark result")
            return
        }

        #expect(result.suiteVersion == BenchmarkSuite.version)
        #expect(result.caseResults.count == BenchmarkSuite.cases.count)
        #expect(result.score == BenchmarkSuite.cases.count)
        #expect(result.tokensPerSecond > 0)
        #expect(runner.completedSteps == runner.totalSteps)
    }
}

@MainActor
private final class FakeBenchmarkEngine: InferenceEngineProtocol {
    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        progress(1)
    }

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.text(Self.answer(for: prompt)))
            continuation.yield(
                .info(
                    InferenceInfo(
                        tokensPerSecond: 42,
                        generatedTokens: 8,
                        stopReason: .stop
                    )
                )
            )
            continuation.finish()
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }

    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}

    nonisolated private static func answer(for prompt: String) -> String {
        if prompt.contains("яблок") { return "5" }
        if prompt.contains("17 × 6") { return "102" }
        if prompt.contains("розы") { return "нет" }
        if prompt.contains("прекрасный") { return "прекрасный" }
        if prompt.contains("print(2") { return "14" }
        if prompt.contains("Иван") { return #"{"name":"Иван","age":34}"# }
        if prompt.contains("планет") { return "8" }
        if prompt.contains("Кошка") { return "The cat is sleeping" }
        if prompt.contains("Австралии") { return "Канберра" }
        return "не знаю"
    }
}
