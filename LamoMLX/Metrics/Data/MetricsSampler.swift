import Foundation
import MLX
import Observation

/// One system reading. Optional values keep "not available" separate from a
/// real zero: nil MLX values mean the model is not loaded, while a zero
/// reading is still data. Plain integers instead of `Memory.Snapshot` keep
/// the type `Equatable`, so an unchanged reading never invalidates a view.
struct MetricsSample: Equatable {
    var mlxActive: Int?
    var mlxPeak: Int?
    var mlxCache: Int?
    var mlxLimit: Int?
    var footprint: Int?
    var freeMemory: Int?
    /// Memory the OS still lets this process allocate. iOS only; nil elsewhere.
    var availableMemory: Int?
    var physicalMemory: Int = 0
    var thermalState: ProcessInfo.ThermalState = .nominal
    var lowPowerMode = false

    /// Active MLX allocation against the MLX limit.
    var mlxUsage: Double? {
        guard let mlxActive, let mlxLimit, mlxLimit > 0 else { return nil }
        return MetricsFormatter.share(mlxActive, of: mlxLimit)
    }
}

/// Polls the system and the transcript outside the view body.
///
/// The sheet does not observe `ChatModel.messages` directly: during streaming
/// that array changes every 40 ms, and a dashboard has no use for 25 updates
/// a second. Instead the sampler reads the model on its own clock — twice a
/// second while generating, every two seconds otherwise — and publishes a
/// value only when it differs from the last one. Polling stops when the
/// sheet closes or the app leaves the foreground.
@MainActor
@Observable
final class MetricsSampler {
    /// Whether anything has been read. Views wait for it, so the first numbers
    /// are there at once instead of counting up from zero.
    private(set) var hasReading = false
    private(set) var sample = MetricsSample()
    private(set) var stats = ConversationStats()
    private(set) var context = ContextUsage(limit: 1)
    private(set) var timeline = MetricsTimeline()
    /// The answer being written, as far as it has got.
    private(set) var liveAnswer: AnswerMetrics?
    /// Decode speed of the answer being written, once there is enough of it.
    var liveSpeed: Double? {
        guard let liveAnswer, liveAnswer.generationSeconds >= 0.5 else { return nil }
        return liveAnswer.tokensPerSecond
    }
    /// Every model that has answered on this device, fastest first.
    private(set) var modelSpeeds: [ModelSpeed] = []

    @ObservationIgnored private weak var model: ChatModel?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var isActive = false
    /// What does not change while an answer is written: the instructions, the
    /// tools and the size of the finished messages.
    @ObservationIgnored private var fixedContext: ContextUsage?
    @ObservationIgnored private var messageTokens: [UUID: Int] = [:]

    static let generatingInterval: Duration = .milliseconds(500)
    static let idleInterval: Duration = .seconds(2)

    func start(model: ChatModel) {
        self.model = model
        isActive = true
        modelStateChanged()
    }

    func stop() {
        isActive = false
        loop?.cancel()
        loop = nil
    }

    func setActive(_ active: Bool) {
        guard active != isActive, model != nil else { return }
        isActive = active
        if active {
            modelStateChanged()
        } else {
            loop?.cancel()
            loop = nil
        }
    }

    /// Generation started or ended, or the model was loaded or unloaded:
    /// read immediately and switch the polling rate.
    func modelStateChanged() {
        guard isActive, let model else { return }
        fixedContext = model.fixedContext
        messageTokens.removeAll()
        let speeds = ModelSpeed.measured(in: model.conversations)
        if speeds != modelSpeeds { modelSpeeds = speeds }
        refresh()
        restartLoop()
    }

    // MARK: - Reading

    private func refresh() {
        guard let model else { return }
        let now = ProcessInfo.processInfo.systemUptime

        let reading = Self.readSystem(isModelLoaded: model.isReady)
        if reading != sample { sample = reading }

        timeline.append(.init(time: now, memory: reading.footprint))

        let nextStats = ConversationStats(messages: model.messages)
        if nextStats != stats { stats = nextStats }

        let nextContext = model.contextUsage(fixed: fixedContext) { tokens(of: $0) }
        if nextContext != context { context = nextContext }

        let answer = model.answerMeter?.reading(at: now)
        if answer != liveAnswer { liveAnswer = answer }
        if !hasReading { hasReading = true }
    }

    /// Counting the text of an attached file is work; a finished message is
    /// counted once.
    private func tokens(of message: ChatMessage) -> Int {
        if let known = messageTokens[message.id] { return known }
        let tokens = ChatContextPlanner.estimatedTokens(for: message)
        if !message.isStreaming { messageTokens[message.id] = tokens }
        return tokens
    }

    private static func readSystem(isModelLoaded: Bool) -> MetricsSample {
        var reading = MetricsSample(
            footprint: SystemProbe.processFootprint(),
            freeMemory: SystemProbe.freeMemory(),
            availableMemory: GenerationMemoryBudget.availableBytes,
            physicalMemory: Int(ProcessInfo.processInfo.physicalMemory),
            thermalState: ProcessInfo.processInfo.thermalState,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        // The simulator has no Metal device MLX can use; asking MLX for its
        // counters there aborts the process (and every iOS preview with it).
        #if !targetEnvironment(simulator)
            reading.mlxLimit = Memory.memoryLimit
            if isModelLoaded {
                let snapshot = Memory.snapshot()
                reading.mlxActive = snapshot.activeMemory
                reading.mlxPeak = snapshot.peakMemory
                reading.mlxCache = snapshot.cacheMemory
            }
        #endif
        return reading
    }

    private func restartLoop() {
        loop?.cancel()
        loop = nil
        guard isActive else { return }

        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let generating = self.model?.isGenerating ?? false
                let interval = generating ? Self.generatingInterval : Self.idleInterval
                do {
                    // Tolerance lets the system coalesce this wake-up with
                    // other timers instead of waking the CPU just for it.
                    try await Task.sleep(for: interval, tolerance: interval / 5)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                self.refresh()
            }
        }
    }
}
