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

    @Test func finalNumberUsesTheConclusion() {
        #expect(BenchmarkScoring.matches("3 + 4 - 2 = 5", check: .finalNumber(5)))
        #expect(
            !BenchmarkScoring.matches(
                "Сначала получаем 5, но это ошибка. Ответ: 6",
                check: .finalNumber(5))
        )
    }

    @Test func containsIgnoresCaseAndPunctuation() {
        #expect(BenchmarkScoring.matches("Канберра.", check: .contains("канберра")))
        #expect(BenchmarkScoring.matches("НЕТ, не следует.", check: .contains("нет")))
    }

    @Test func optionAcceptsAVerdictWithExplanation() {
        #expect(BenchmarkScoring.matches("Нет, не следует.", check: .oneOf(["нет"])))
        #expect(BenchmarkScoring.matches("Object", check: .oneOf(["object", "объект"])))
        #expect(
            BenchmarkScoring.matches(
                "typeof null возвращает object",
                check: .oneOf(["object", "объект"])))
        #expect(!BenchmarkScoring.matches("Да", check: .oneOf(["нет"])))
    }

    @Test func exactRequiresTheWholeAnswer() {
        #expect(BenchmarkScoring.matches("Канберра.", check: .exact("канберра")))
        #expect(
            !BenchmarkScoring.matches(
                "Столица — Канберра", check: .exact("канберра"))
        )
    }

    @Test func wordCountCountsNormalizedWords() {
        #expect(
            BenchmarkScoring.matches(
                "белая холодная зима", check: .wordCount(3)))
        #expect(!BenchmarkScoring.matches("зима", check: .wordCount(3)))
    }

    @Test func boundedWordsRejectsLongPaddedAnswer() {
        #expect(
            BenchmarkScoring.matches(
                "синий дом", check: .boundedWords(["син"], maxWords: 3)))
        #expect(
            !BenchmarkScoring.matches(
                "синий дом стоит на улице", check: .boundedWords(["син"], maxWords: 3))
        )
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

    @Test func strictJSONRejectsSurroundingProse() {
        let fields = ["name": "Иван", "age": "34"]
        #expect(
            BenchmarkScoring.matches(
                #"{"name": "Иван", "age": 34}"#, check: .jsonStrict(fields))
        )
        #expect(
            !BenchmarkScoring.matches(
                #"Вот JSON: {"name": "Иван", "age": 34}"#,
                check: .jsonStrict(fields))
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
        #expect(ids.count >= 20)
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
        #expect(BenchmarkSuite.speedSettings.temperature == 0)
        #expect(BenchmarkSuite.speedSettings.maxTokens == 128)
    }

    @Test func longContextPromptIsSubstantial() {
        #expect(
            BenchmarkSuite.longContextPrompt.count
                >= BenchmarkSuite.longContextCharacters)
        #expect(BenchmarkSuite.longContextMaxTokens < BenchmarkSuite.speedMaxTokens)
    }

    @Test @MainActor func runnerRecordsQualityAndPerformance() async {
        let runner = BenchmarkRunner(engine: FakeBenchmarkEngine())
        runner.start(models: [.fourBit])

        for _ in 0..<500 {
            if runner.phase == .finished { break }
            try? await Task.sleep(for: .milliseconds(5))
        }

        #expect(runner.phase == .finished)
        guard let result = runner.results.first else {
            Issue.record("Expected one benchmark result")
            return
        }

        #expect(result.suiteVersion == BenchmarkSuite.version)
        #expect(result.caseResults.count == BenchmarkSuite.cases.count)
        #expect(result.score == BenchmarkSuite.cases.count)
        #expect(result.stats.categoryScores.count == BenchmarkCategory.allCases.count)
        #expect(result.stats.categoryScores.allSatisfy { $0.passed == $0.total })
        #expect(result.stats.decodeTokensPerSecondMedian > 0)
        #expect(result.stats.speedSamples.count == BenchmarkSuite.speedRuns)
        #expect(result.stats.longContextCharacters > 0)
        #expect(runner.completedSteps == runner.totalSteps)
    }

    @Test @MainActor func savedResultIsOfferedAsCached() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXBenchmarkCache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let device = BenchmarkDevice(
            machine: "MacTest", chip: "Test Chip", os: "macOS 27.0",
            physicalMemoryBytes: 24_000_000_000)
        let result = BenchmarkResult(
            model: .fourBit,
            suiteVersion: BenchmarkSuite.version,
            score: 1,
            caseCount: 1,
            stats: BenchmarkStats(loadSeconds: 2),
            device: device)
        let store = BenchmarkResultStore(directory: directory)
        store.save([result])

        let runner = BenchmarkRunner(
            engine: FakeBenchmarkEngine(), resultStore: store, device: device)
        #expect(runner.cachedResult(for: ModelVariant.fourBit.id)?.score == 1)
        #expect(runner.cachedModelIDs.contains(ModelVariant.fourBit.id))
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
        if prompt == BenchmarkSuite.speedPrompt { return "Зима пришла." }
        if prompt == BenchmarkSuite.longContextPrompt {
            return "Это текст о локальной модели."
        }
        guard
            let testCase = BenchmarkSuite.cases.first(where: {
                $0.prompt == prompt
            })
        else { return "не знаю" }

        switch testCase.check {
        case .number(let value), .finalNumber(let value):
            return "\(value)"
        case .contains(let value), .exact(let value):
            return value
        case .oneOf(let options):
            return options.first ?? ""
        case .allWords(let words):
            return words.joined(separator: " ")
        case .boundedWords(let words, _):
            return words.joined(separator: " ")
        case .wordCount(let count):
            return Array(repeating: "слово", count: count).joined(separator: " ")
        case .json(let fields), .jsonStrict(let fields):
            let body = fields.keys.sorted().map {
                "\"\($0)\":\"\(fields[$0] ?? "")\""
            }.joined(separator: ",")
            return "{\(body)}"
        }
    }
}
