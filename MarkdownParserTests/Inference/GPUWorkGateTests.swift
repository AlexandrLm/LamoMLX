import Foundation
import MLX
import Testing

@testable import LamoMLX

/// Each test uses its own gate: suspending the shared one would stop the
/// engines of other tests.
@Suite(.serialized)
nonisolated struct GPUWorkGateTests {
    @Test func anMLXErrorIsThrownInsteadOfEndingTheProcess() async {
        let gate = GPUWorkGate()
        await #expect(throws: MLXError.self) {
            try await gate.perform { _ in
                // The generation loop runs in a task of its own.
                await Task {
                    let sum = MLXArray(0..<10, [2, 5]) + MLXArray(0..<15, [3, 5])
                    sum.eval()
                }.value
            }
        }
        // The gate is usable afterwards.
        let value = try? await gate.perform { _ in (MLXArray(2) + MLXArray(3)).item(Int.self) }
        #expect(value == 5)
    }

    @Test func aLoopStopsAtTheFirstMLXError() async {
        let gate = GPUWorkGate()
        await #expect(throws: MLXError.self) {
            try await gate.perform { work in
                _ = MLXArray(0..<10, [2, 5]) + MLXArray(0..<15, [3, 5])
                try work.check()
                Issue.record("The error was not seen")
            }
        }
    }

    @Test func suspendingCancelsRunningWorkAndWaitsForIt() async {
        let gate = GPUWorkGate()
        let started = Signal()
        let finished = Flag()
        let work = Task {
            try await gate.perform { _ in
                await started.open()
                try? await Task.sleep(for: .seconds(60))
                finished.set()
            }
        }
        await started.wait()

        gate.suspend(waitingUpTo: 5)

        #expect(finished.isSet)
        await #expect(throws: GPUWorkInterrupted.self) { try await work.value }
    }

    @Test func nothingStartsInTheBackground() async {
        let gate = GPUWorkGate()
        gate.suspend()
        await #expect(throws: GPUWorkInterrupted.self) {
            try await gate.perform { _ in Issue.record("Work ran in the background") }
        }
        gate.resume()
        await #expect(throws: Never.self) { try await gate.perform { _ in } }
    }

    @Test func backgroundJobsRepeatAfterTheReturn() async throws {
        let gate = GPUWorkGate()
        let started = Signal()
        let attempts = Counter()
        let job = Task {
            try await gate.performWhenActive {
                try await gate.perform { _ in
                    if attempts.increment() == 1 {
                        await started.open()
                        try await Task.sleep(for: .seconds(60))
                    }
                    return attempts.value
                }
            }
        }
        await started.wait()
        gate.suspend(waitingUpTo: 5)
        gate.resume()
        #expect(try await job.value == 2)
    }

    @Test func cancellingTheCallerIsNotAnInterruption() async {
        let gate = GPUWorkGate()
        let started = Signal()
        let work = Task {
            try await gate.perform { _ in
                await started.open()
                try await Task.sleep(for: .seconds(60))
            }
        }
        await started.wait()
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
    }
}

nonisolated private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

nonisolated private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() -> Int { lock.withLock { count += 1; return count } }
}

/// Opens once and lets every waiter through.
private actor Signal {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}
