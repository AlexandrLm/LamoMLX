import Foundation
import MLX
import Observation

struct BenchmarkCase: Identifiable, Sendable {
    let id: String
    let title: String
    let prompt: String
    let expected: String
}

struct BenchmarkResult: Identifiable, Sendable {
    let id: UUID
    let model: ModelVariant
    let score: Int
    let caseCount: Int
    let tokensPerSecond: Double
    let timeToFirstToken: Double
    let loadSeconds: Double
    let memoryBytes: Int
    let error: String?

    init(
        model: ModelVariant,
        score: Int,
        caseCount: Int,
        tokensPerSecond: Double,
        timeToFirstToken: Double,
        loadSeconds: Double,
        memoryBytes: Int,
        error: String?
    ) {
        self.id = UUID()
        self.model = model
        self.score = score
        self.caseCount = caseCount
        self.tokensPerSecond = tokensPerSecond
        self.timeToFirstToken = timeToFirstToken
        self.loadSeconds = loadSeconds
        self.memoryBytes = memoryBytes
        self.error = error
    }
}

/// Runs short, identical tasks against each selected checkpoint. Models are
/// loaded one at a time and unloaded between runs, so the comparison does not
/// depend on which model happened to be active in the chat.
@MainActor
@Observable
final class BenchmarkRunner {
    enum Phase: Equatable {
        case idle
        case running
        case stopping
        case finished
    }

    static let cases: [BenchmarkCase] = [
        BenchmarkCase(
            id: "capital",
            title: "Столица",
            prompt: "Столица Австралии? Ответь одним словом.",
            expected: "канберра"
        ),
        BenchmarkCase(
            id: "math",
            title: "Арифметика",
            prompt: "Сколько будет 17 × 6? Ответь только числом.",
            expected: "102"
        ),
        BenchmarkCase(
            id: "symbol",
            title: "Химия",
            prompt: "Назови химический символ золота. Ответь только символом.",
            expected: "au"
        ),
    ]

    /// Deterministic decoding keeps the comparison between quantizations fair.
    static let settings = GenerationSettings(
        temperature: 0.1,
        topP: 1.0,
        topK: 1,
        repetitionPenalty: 1.0,
        maxTokens: 512,
        contextTokens: ModelCatalog.defaultContextTokens
    )

    private(set) var phase: Phase = .idle
    private(set) var results: [BenchmarkResult] = []
    private(set) var currentModelTitle = ""
    private(set) var currentCaseTitle = ""
    private(set) var completedSteps = 0
    private(set) var totalSteps = 0

    private let engine: any InferenceEngineProtocol
    private var runTask: Task<Void, Never>?

    init(engine: (any InferenceEngineProtocol)? = nil) {
        self.engine = engine ?? InferenceEngine()
    }

    var isRunning: Bool {
        phase == .running || phase == .stopping
    }

    var isStopping: Bool {
        phase == .stopping
    }

    var progress: Double {
        guard totalSteps > 0 else { return 0 }
        return Double(completedSteps) / Double(totalSteps)
    }

    func start(models: [ModelVariant]) {
        guard !isRunning, !models.isEmpty else { return }

        results = []
        completedSteps = 0
        totalSteps = models.count * Self.cases.count
        phase = .running

        runTask = Task { [weak self] in
            guard let self else { return }
            await self.run(models: models)
        }
    }

    func stop() {
        guard isRunning else { return }
        phase = .stopping
        runTask?.cancel()
    }

    private func run(models: [ModelVariant]) async {
        let clock = ContinuousClock()
        await engine.unload()

        for model in models {
            if Task.isCancelled { break }
            currentModelTitle = model.title
            await runOne(model, clock: clock)
            if Task.isCancelled { break }
        }

        currentModelTitle = ""
        currentCaseTitle = ""
        runTask = nil
        phase = Task.isCancelled ? .idle : .finished
    }

    private func runOne(_ model: ModelVariant, clock: ContinuousClock) async {
        currentCaseTitle = ""
        let loadStart = clock.now

        do {
            try await engine.load(
                modelID: model.id,
                settings: Self.settings,
                history: [],
                progress: { _ in }
            )
        } catch {
            let loadSeconds = Self.seconds(loadStart.duration(to: clock.now))
            if !Task.isCancelled {
                results.append(
                    BenchmarkResult(
                        model: model,
                        score: 0,
                        caseCount: Self.cases.count,
                        tokensPerSecond: 0,
                        timeToFirstToken: 0,
                        loadSeconds: loadSeconds,
                        memoryBytes: 0,
                        error: error.localizedDescription
                    )
                )
            }
            await engine.unload()
            return
        }

        let loadSeconds = Self.seconds(loadStart.duration(to: clock.now))

        if Task.isCancelled {
            await engine.unload()
            return
        }

        var score = 0
        var speeds: [Double] = []
        var ttfts: [Double] = []
        var errorMessage: String?

        for testCase in Self.cases {
            if Task.isCancelled { break }

            currentCaseTitle = testCase.title
            await engine.clear()

            var answer = ""
            var firstEvent: ContinuousClock.Instant?
            var speed: Double?
            let caseStart = clock.now

            do {
                for try await event in engine.stream(prompt: testCase.prompt) {
                    if Task.isCancelled { break }
                    if firstEvent == nil {
                        firstEvent = clock.now
                    }

                    switch event {
                    case .text(let chunk):
                        answer += chunk
                    case .reasoning, .tool:
                        break
                    case .info(let tokensPerSecond):
                        speed = tokensPerSecond
                    }
                }
            } catch {
                if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }

            if Task.isCancelled { break }

            if Self.matches(answer, expected: testCase.expected) {
                score += 1
            }
            if let firstEvent {
                ttfts.append(Self.seconds(caseStart.duration(to: firstEvent)))
            }
            if let speed {
                speeds.append(speed)
            }
            completedSteps += 1
        }

        if Task.isCancelled {
            await engine.unload()
            return
        }

        let memory = Memory.snapshot()
        results.append(
            BenchmarkResult(
                model: model,
                score: score,
                caseCount: Self.cases.count,
                tokensPerSecond: speeds.isEmpty
                    ? 0 : speeds.reduce(0, +) / Double(speeds.count),
                timeToFirstToken: ttfts.isEmpty
                    ? 0 : ttfts.reduce(0, +) / Double(ttfts.count),
                loadSeconds: loadSeconds,
                memoryBytes: memory.activeMemory,
                error: errorMessage
            )
        )

        await engine.unload()
    }

    private static func matches(_ answer: String, expected: String) -> Bool {
        let expectedToken = normalized(expected)
        return normalized(answer)
            .split(whereSeparator: \.isWhitespace)
            .contains { String($0) == expectedToken }
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .filter { $0.isLetter || $0.isNumber || $0.isWhitespace }
    }

    private static func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds)
            + Double(components.attoseconds) / 1_000_000_000_000_000_000
    }
}
