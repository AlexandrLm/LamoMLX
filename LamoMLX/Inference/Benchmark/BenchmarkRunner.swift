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
    private(set) var currentStage = ""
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
    private let device: BenchmarkDevice
    private let clock = ContinuousClock()
    private var runTask: Task<Void, Never>?
    /// Highest observed `activeMemory` during the current model run. MLX's own
    /// `peakMemory` is a process-wide high-water mark, so it would include the
    /// previous checkpoint and the chat session.
    private var observedPeakMemory = 0

    init(
        engine: (any InferenceEngineProtocol)? = nil,
        resultStore: BenchmarkResultStore? = nil,
        device: BenchmarkDevice = .current()
    ) {
        self.engine = engine ?? InferenceEngine()
        self.resultStore = resultStore
        self.device = device
        self.results = resultStore?.load(for: device) ?? []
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

    /// A stored measurement for this device and suite, if the model was already
    /// run. The UI uses it to skip models instead of loading them again.
    func cachedResult(for modelID: String) -> BenchmarkResult? {
        results.first {
            $0.model.id == modelID && $0.device.identifier == device.identifier
        }
    }

    var cachedModelIDs: Set<String> {
        Set(results.map(\.model.id))
    }

    func start(models: [ModelVariant]) {
        guard !isRunning, !models.isEmpty else { return }

        completedSteps = 0
        totalSteps =
            models.count
            * (BenchmarkSuite.warmupRuns + Self.cases.count
                + BenchmarkSuite.speedRuns + BenchmarkSuite.longContextRuns)
        isLoadingModel = false
        modelLoadProgress = 0
        currentStage = ""
        currentCaseTitle = ""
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

    // MARK: - Run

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
        currentStage = ""
        runTask = nil
        phase = Task.isCancelled ? .idle : .finished
    }

    private func runOne(_ model: ModelVariant) async {
        currentStage = String(localized: "Загрузка")
        currentCaseTitle = ""
        isLoadingModel = true
        modelLoadProgress = 0
        let energyStart = EnergyProbe.snapshot()
        let loadStart = clock.now

        do {
            // Benchmarks must stay reproducible and offline: no tool calls and
            // no automatic link reading in the measured session.
            try await engine.load(
                model: model,
                settings: model.adaptedSettings(Self.settings),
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
            completedSteps +=
                BenchmarkSuite.warmupRuns + Self.cases.count
                + BenchmarkSuite.speedRuns + BenchmarkSuite.longContextRuns
            let loadSeconds = Self.seconds(loadStart.duration(to: clock.now))
            if !Task.isCancelled {
                append(
                    BenchmarkResult(
                        model: model,
                        suiteVersion: BenchmarkSuite.version,
                        score: 0,
                        caseCount: Self.cases.count,
                        stats: BenchmarkStats(loadSeconds: loadSeconds),
                        device: device,
                        error: error.localizedDescription
                    )
                )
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

        observedPeakMemory = 0
        sampleMemory()

        // Warmup: the first generation pays MLX kernel compilation, so its
        // numbers are recorded separately instead of polluting the median.
        currentStage = String(localized: "Прогрев")
        currentCaseTitle = ""
        let warmup = await measure(prompt: BenchmarkSuite.warmupPrompt)
        completedSteps += 1
        sampleMemory()

        let (caseResults, errorMessage) = await runQualityCases()
        if Task.isCancelled {
            await engine.unload()
            return
        }

        currentStage = String(localized: "Скорость")
        currentCaseTitle = Self.shortPromptLabel
        _ = try? await engine.apply(
            settings: model.adaptedSettings(BenchmarkSuite.speedSettings), history: [])
        let speedSamples = await runSamples(
            prompt: BenchmarkSuite.speedPrompt,
            runs: BenchmarkSuite.speedRuns)

        if Task.isCancelled {
            await engine.unload()
            return
        }

        currentStage = String(localized: "Длинный контекст")
        currentCaseTitle = Self.longPromptLabel
        _ = try? await engine.apply(
            settings: model.adaptedSettings(BenchmarkSuite.longContextSettings), history: [])
        let longSamples = await runSamples(
            prompt: BenchmarkSuite.longContextPrompt,
            runs: BenchmarkSuite.longContextRuns)

        if Task.isCancelled {
            await engine.unload()
            return
        }

        let energy = EnergyProbe.turnEnergy(since: energyStart).joules
        let stats = Self.makeStats(
            loadSeconds: loadSeconds,
            warmup: warmup,
            caseResults: caseResults,
            speedSamples: speedSamples,
            longSamples: longSamples,
            peakMemory: observedPeakMemory,
            energyJoules: energy)

        append(
            BenchmarkResult(
                model: model,
                suiteVersion: BenchmarkSuite.version,
                score: caseResults.filter(\.passed).count,
                caseCount: Self.cases.count,
                stats: stats,
                caseResults: caseResults,
                device: device,
                error: errorMessage
            )
        )

        currentCaseTitle = ""
        currentStage = ""
        await engine.unload()
    }

    private func runQualityCases() async -> ([BenchmarkCaseResult], String?) {
        var results: [BenchmarkCaseResult] = []
        var firstError: String?
        currentStage = String(localized: "Задания")

        for testCase in Self.cases {
            if Task.isCancelled { break }
            currentCaseTitle = testCase.displayTitle
            let measurement = await measure(prompt: testCase.prompt)
            sampleMemory()

            let answer = measurement.answer.trimmingCharacters(
                in: .whitespacesAndNewlines)
            let passed =
                measurement.error == nil
                && BenchmarkScoring.matches(answer, check: testCase.check)
            if let error = measurement.error, firstError == nil {
                firstError = error
            }

            results.append(
                BenchmarkCaseResult(
                    id: testCase.id,
                    title: testCase.title,
                    category: testCase.category,
                    passed: passed,
                    answer: answer,
                    durationSeconds: measurement.duration,
                    timeToFirstToken: measurement.timeToFirstToken,
                    tokensPerSecond: measurement.decodeTokensPerSecond,
                    generatedTokens: measurement.generatedTokens,
                    error: measurement.error
                )
            )
            completedSteps += 1
        }
        return (results, firstError)
    }

    private func runSamples(prompt: String, runs: Int) async -> [BenchmarkSample] {
        var samples: [BenchmarkSample] = []
        for _ in 0..<runs {
            if Task.isCancelled { break }
            let measurement = await measure(prompt: prompt)
            sampleMemory()
            samples.append(
                BenchmarkSample(
                    timeToFirstToken: measurement.timeToFirstToken,
                    decodeTokensPerSecond: measurement.decodeTokensPerSecond,
                    generatedTokens: measurement.generatedTokens))
            completedSteps += 1
        }
        return samples
    }

    // MARK: - Measurement

    private struct Measurement {
        var answer = ""
        var timeToFirstToken: Double = 0
        var duration: Double = 0
        var generatedTokens = 0
        var engineSpeed: Double = 0
        var error: String?

        var decodeTokensPerSecond: Double {
            let window = duration - timeToFirstToken
            guard window > 0.001, generatedTokens > 1 else { return engineSpeed }
            // The first token is counted in TTFT, so only the remaining tokens
            // belong to the decode window.
            return Double(generatedTokens - 1) / window
        }
    }

    private func measure(prompt: String) async -> Measurement {
        await engine.clear()
        let start = clock.now
        var firstEvent: ContinuousClock.Instant?
        var measurement = Measurement()

        do {
            for try await event in engine.stream(prompt: prompt) {
                if Task.isCancelled { break }
                switch event {
                case .reasoning:
                    if firstEvent == nil { firstEvent = clock.now }
                case .text(let chunk):
                    if firstEvent == nil { firstEvent = clock.now }
                    measurement.answer += chunk
                case .info(let info):
                    measurement.generatedTokens = info.generatedTokens
                    measurement.engineSpeed = info.tokensPerSecond
                case .tool:
                    break
                }
            }
        } catch {
            if !Task.isCancelled {
                measurement.error = error.localizedDescription
            }
        }

        measurement.duration = Self.seconds(start.duration(to: clock.now))
        if let firstEvent {
            measurement.timeToFirstToken = Self.seconds(
                start.duration(to: firstEvent))
        }
        return measurement
    }

    private func sampleMemory() {
        observedPeakMemory = max(observedPeakMemory, Memory.snapshot().activeMemory)
    }

    private func append(_ result: BenchmarkResult) {
        results.removeAll {
            $0.model.id == result.model.id
                && $0.device.identifier == result.device.identifier
        }
        results.append(result)
        sortResults()
        persistResults()
    }

    private func sortResults() {
        let order = Dictionary(
            uniqueKeysWithValues: ModelCatalog.variants.enumerated().map {
                ($0.element.id, $0.offset)
            })
        results.sort {
            let left = order[$0.model.id] ?? .max
            let right = order[$1.model.id] ?? .max
            if left == right { return $0.model.title < $1.model.title }
            return left < right
        }
    }

    private func persistResults() {
        resultStore?.save(results)
    }

    // MARK: - Aggregation

    private static func makeStats(
        loadSeconds: Double,
        warmup: Measurement,
        caseResults: [BenchmarkCaseResult],
        speedSamples: [BenchmarkSample],
        longSamples: [BenchmarkSample],
        peakMemory: Int,
        energyJoules: Double?
    ) -> BenchmarkStats {
        let shortTTFT = speedSamples.map(\.timeToFirstToken).filter { $0 > 0 }
        let shortDecode = speedSamples.map(\.decodeTokensPerSecond).filter { $0 > 0 }
        // A test double may not report token counts; fall back to the quality
        // answers so progress and seeded results still carry a speed value.
        let decodePool =
            shortDecode.isEmpty
            ? caseResults.map(\.tokensPerSecond).filter { $0 > 0 }
            : shortDecode

        let longTTFT = longSamples.map(\.timeToFirstToken).filter { $0 > 0 }
        let longDecode = longSamples.map(\.decodeTokensPerSecond).filter { $0 > 0 }

        let categoryScores = BenchmarkCategory.allCases.compactMap {
            category -> BenchmarkCategoryScore? in
            let cases = caseResults.filter { $0.category == category }
            guard !cases.isEmpty else { return nil }
            return BenchmarkCategoryScore(
                category: category,
                passed: cases.filter(\.passed).count,
                total: cases.count)
        }

        return BenchmarkStats(
            loadSeconds: loadSeconds,
            warmupSeconds: warmup.duration,
            timeToFirstTokenMedian: median(shortTTFT),
            timeToFirstTokenP90: percentile(shortTTFT, 0.9),
            decodeTokensPerSecondMedian: median(decodePool),
            decodeTokensPerSecondP90: percentile(decodePool, 0.9),
            decodeTokensPerSecondMin: decodePool.min() ?? 0,
            decodeTokensPerSecondMax: decodePool.max() ?? 0,
            decodeVariability: shortDecode.isEmpty ? 0 : variability(decodePool),
            longContextTimeToFirstToken: median(longTTFT),
            longContextDecodeTokensPerSecond: median(longDecode),
            longContextCharacters: BenchmarkSuite.longContextPrompt.count,
            peakMemoryBytes: peakMemory,
            energyJoules: energyJoules,
            speedSamples: speedSamples,
            categoryScores: categoryScores)
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

    /// Nearest-rank percentile. With three samples p90 is effectively the
    /// slowest run, which is what a user feels on a throttling phone.
    private static func percentile(_ values: [Double], _ fraction: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let rank = Int((Double(sorted.count - 1) * fraction).rounded(.up))
        return sorted[min(sorted.count - 1, max(0, rank))]
    }

    private static func variability(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        guard mean > 0 else { return 0 }
        let variance =
            values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
            / Double(values.count)
        return variance.squareRoot() / mean
    }

    private static func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds)
            + Double(components.attoseconds) / 1_000_000_000_000_000_000
    }

    private static let shortPromptLabel = String(localized: "Короткий ответ")
    private static let longPromptLabel = String(localized: "Длинный контекст")
}
