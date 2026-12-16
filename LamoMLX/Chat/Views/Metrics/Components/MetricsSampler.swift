import Foundation
import MLX
import Observation

/// One system reading. Optional values keep "not available" separate from a
/// real zero: a nil MLX snapshot means the model is not loaded, while a zero
/// reading is still data.
struct MetricsSample {
    var memory: Memory.Snapshot?
    var footprint: Int?
    var freeMemory: Int?
    /// Memory the OS still lets this process allocate. iOS only; nil elsewhere.
    var availableMemory: Int?
    var physicalMemory: Int = 0
    var thermalState: ProcessInfo.ThermalState = .nominal
    var lowPowerMode = false
}

/// Polls the system outside the view body. The interval is slow while the
/// model is idle and faster during generation; polling stops when the screen
/// or the app is inactive.
@MainActor
@Observable
final class MetricsSampler {
    private(set) var sample = MetricsSample()
    private(set) var lastSampleAt: Date?

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var isModelLoaded = false
    @ObservationIgnored private var isGenerating = false

    static let generatingInterval: Duration = .milliseconds(500)
    static let idleInterval: Duration = .seconds(2.5)

    func start(isModelLoaded: Bool, isGenerating: Bool) {
        isActive = true
        self.isModelLoaded = isModelLoaded
        self.isGenerating = isGenerating
        refresh()
        restartLoop()
    }

    func stop() {
        isActive = false
        loop?.cancel()
        loop = nil
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            refresh()
            restartLoop()
        } else {
            loop?.cancel()
            loop = nil
        }
    }

    func update(isModelLoaded: Bool, isGenerating: Bool) {
        let loadingChanged = isModelLoaded != self.isModelLoaded
        let generatingChanged = isGenerating != self.isGenerating
        self.isModelLoaded = isModelLoaded
        self.isGenerating = isGenerating

        guard isActive else { return }
        if loadingChanged { refresh() }
        if generatingChanged { restartLoop() }
    }

    private func refresh() {
        sample = MetricsSample(
            memory: isModelLoaded ? Memory.snapshot() : nil,
            footprint: SystemProbe.processFootprint(),
            freeMemory: SystemProbe.freeMemory(),
            availableMemory: GenerationMemoryBudget.availableBytes,
            physicalMemory: Int(ProcessInfo.processInfo.physicalMemory),
            thermalState: ProcessInfo.processInfo.thermalState,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        lastSampleAt = .now
    }

    private func restartLoop() {
        loop?.cancel()
        loop = nil
        guard isActive else { return }

        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let interval = self.isGenerating ? Self.generatingInterval : Self.idleInterval
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                self.refresh()
            }
        }
    }
}
