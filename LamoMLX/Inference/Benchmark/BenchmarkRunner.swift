import Foundation
import MLX
import Observation

/// Runs identical tasks against each selected checkpoint. Models are loaded
/// one at a time and unloaded between runs, so the comparison does not depend
/// on which model happened to be active in the chat.
@MainActor
@Observable
final class BenchmarkRunner {
    enum Phase: Equatable {
        case idle
        case running
        case stopping
        case finished
    }

    static let cases = BenchmarkSuite.cases
    static let settings = BenchmarkSuite.settings

    private(set) var phase: Phase = .idle
    private(set) var results: [BenchmarkResult] = []
    private(set) var currentModelTitle = ""
    private(set) var currentCaseTitle = ""
    private(set) var completedSteps = 0
    private(set) var totalSteps = 0
    /// The checkpoint is being loaded for the current model. A multi-gigabyte
    /// load otherwise looks like a frozen run.
    private(set) var isLoadingModel = false
    private(set) var modelLoadProgress: Double = 0

    /// The benchmark owns a second engine; the chat must not load weights while
    /// it holds a checkpoint in memory.
    static private(set) var isHoldingMemory = false

    private let engine: any InferenceEngineProtocol
    private let resultStore: BenchmarkResultStore?
    private var runTask: Task<Void, Never>?

    init(
        engine: (any InferenceEngineProtocol)? = nil,
        persistsResults: Bool = false
    ) {
        self.engine = engine ?? InferenceEngine()
        self.resultStore = persistsResults ? BenchmarkResultStore() : nil
        if persistsResults {
            results = resultStore?.load() ?? []
        }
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
        resultStore?.save(results)
        completedSteps = 0
        totalSteps = models.count * Self.cases.count
        isLoadingModel = false
        modelLoadProgress = 0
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

    /// Cancels and waits until the engine has unloaded the checkpoint. Leaving
    /// the screen must not let a benchmark load race the chat model.
    func stopAndWait() async {
        guard let task = runTask else { return }
        phase = .stopping
        task.cancel()
        await task.value
    }

    private func run(models: [ModelVariant]) async {
        Self.isHoldingMemory = true
        defer { Self.isHoldingMemory = false }
        await engine.unload()

        for model in models {
            if Task.isCancelled { break }
            currentModelTitle = model.title
            await runOne(model)
            if Task.isCancelled { break }
        }

        currentModelTitle = ""
        currentCaseTitle = ""
        runTask = nil
        phase = Task.isCancelled ? .idle : .finished
    }

    private func runOne(_ model: ModelVariant) async {
        currentCaseTitle = ""
        isLoadingModel = true
        modelLoadProgress = 0
        let clock = ContinuousClock()
        let loadStart = clock.now

        do {
            // Benchmarks must stay reproducible and offline: no tool calls and
            // no automatic link reading in the measured session.
            try await engine.load(
                model: model,
                settings: Self.settings,
                history: [],
                toolsEnabled: false,
                progress: { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        self?.modelLoadProgress = fraction
                    }
                }
            )
        } catch {
            isLoadingModel = false
            // A failed load skips every case for this model, so advance the
            // progress by the whole model block instead of leaving it behind.
            completedSteps += Self.cases.count
            let loadSeconds = Self.seconds(loadStart.duration(to: clock.now))
            if !Task.isCancelled {
                results.append(
                    BenchmarkResult(
                        model: model,
                        suiteVersion: BenchmarkSuite.version,
                        score: 0,
                        caseCount: Self.cases.count,
                        tokensPerSecond: 0,
                        timeToFirstToken: 0,
                        loadSeconds: loadSeconds,
                        memoryBytes: 0,
                        error: error.localizedDescription
                    )
                )
                persistResults()
            }
            await engine.unload()
            return
        }

        isLoadingModel = false
        let loadSeconds = Self.seconds(loadStart.duration(to: clock.now))
        if Task.isCancelled {
            await engine.unload()
            return
        }

        var caseResults: [BenchmarkCaseResult] = []
        var errorMessage: String?

        for testCase in Self.cases {
            if Task.isCancelled { break }

            currentCaseTitle = testCase.title
            await engine.clear()

            var answer = ""
            var firstEvent: ContinuousClock.Instant?
            var speed: Double?
            var caseError: String?
            let caseStart = clock.now

            do {
                for try await event in engine.stream(prompt: testCase.prompt) {
                    if Task.isCancelled { break }

                    switch event {
                    case .reasoning:
                        if firstEvent == nil { firstEvent = clock.now }
                    case .text(let chunk):
                        if firstEvent == nil { firstEvent = clock.now }
                        answer += chunk
                    case .info(let info):
                        speed = info.tokensPerSecond
                    case .tool:
                        break
                    }
                }
            } catch {
                if !Task.isCancelled {
                    caseError = error.localizedDescription
                    if errorMessage == nil {
                        errorMessage = error.localizedDescription
                    }
                }
            }

            if Task.isCancelled { break }

            let duration = Self.seconds(caseStart.duration(to: clock.now))
            let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            let passed =
                caseError == nil
                && BenchmarkScoring.matches(trimmed, check: testCase.check)
            let ttft = firstEvent.map { Self.seconds(caseStart.duration(to: $0)) } ?? 0

            caseResults.append(
                BenchmarkCaseResult(
                    id: testCase.id,
                    title: testCase.title,
                    category: testCase.category,
                    passed: passed,
                    answer: trimmed,
                    durationSeconds: duration,
                    timeToFirstToken: ttft,
                    tokensPerSecond: speed ?? 0,
                    error: caseError
                )
            )
            completedSteps += 1
        }

        if Task.isCancelled {
            await engine.unload()
            return
        }

        let speeds = caseResults.map(\.tokensPerSecond).filter { $0 > 0 }
        let ttfts = caseResults.map(\.timeToFirstToken).filter { $0 > 0 }
        let memory = Memory.snapshot()

        results.append(
            BenchmarkResult(
                model: model,
                suiteVersion: BenchmarkSuite.version,
                score: caseResults.filter(\.passed).count,
                caseCount: Self.cases.count,
                tokensPerSecond: speeds.isEmpty
                    ? 0 : speeds.reduce(0, +) / Double(speeds.count),
                timeToFirstToken: ttfts.isEmpty
                    ? 0 : ttfts.reduce(0, +) / Double(ttfts.count),
                loadSeconds: loadSeconds,
                memoryBytes: memory.activeMemory,
                caseResults: caseResults,
                error: errorMessage
            )
        )
        persistResults()

        currentCaseTitle = ""
        await engine.unload()
    }

    private func persistResults() {
        resultStore?.save(results)
    }

    private static func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds)
            + Double(components.attoseconds) / 1_000_000_000_000_000_000
    }
}
