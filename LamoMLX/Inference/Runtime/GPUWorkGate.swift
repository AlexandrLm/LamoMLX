import Foundation
import MLX

/// MLX work was stopped because the app left the foreground. Callers either
/// retry after `GPUWorkGate.waitUntilResumed()` or tell the user what happened.
nonisolated struct GPUWorkInterrupted: LocalizedError, Equatable {
    var errorDescription: String? {
        String(localized: "Ответ прерван: приложение свернули, а iOS не даёт считать на GPU в фоне.")
    }
}

/// Every MLX computation in the app runs through this gate.
///
/// iOS rejects GPU work submitted from the background. MLX reports that as an
/// error, and without a scoped handler an MLX error ends the process. The gate
/// does both jobs in one place: it cancels running work when the app leaves
/// the foreground, and it turns any MLX error into a Swift error.
nonisolated final class GPUWorkGate: @unchecked Sendable {
    static let shared = GPUWorkGate()

    /// Handed to the running work so long loops can stop on the first MLX
    /// error: arrays produced after a failure hold garbage.
    nonisolated struct Work: Sendable {
        fileprivate let errors: ErrorBox

        func check() throws { try errors.check() }
    }

    private final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelHandler: (@Sendable () -> Void)?
        private var interrupted = false

        var wasInterrupted: Bool { lock.withLock { interrupted } }

        func onInterrupt(_ handler: @escaping @Sendable () -> Void) {
            let runNow = lock.withLock {
                cancelHandler = handler
                return interrupted
            }
            if runNow { handler() }
        }

        func interrupt() {
            let handler = lock.withLock {
                interrupted = true
                return cancelHandler
            }
            handler?()
        }
    }

    private let condition = NSCondition()
    private var suspended = false
    private var suspensions = 0
    private var jobs: [ObjectIdentifier: Job] = [:]
    private var resumeWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    var isSuspended: Bool { condition.withLock { suspended } }

    /// Grows with every suspension. Work that cannot be cancelled compares it
    /// before and after to learn that it crossed the background.
    var suspensionCount: Int { condition.withLock { suspensions } }

    // MARK: - Running work

    /// Runs `body` with MLX errors converted to thrown ones. Throws
    /// `GPUWorkInterrupted` when the app is, or goes, in the background.
    func perform<T: Sendable>(
        _ body: @escaping @Sendable (Work) async throws -> T
    ) async throws -> T {
        let job = Job()
        let task = Task {
            guard self.begin(job) else { throw GPUWorkInterrupted() }
            defer { self.end(job) }
            #if os(macOS)
                // macOS naps an app whose windows are covered, and the answer
                // it is writing takes at least twice as long.
                let activity = BackgroundActivity.begin(reason: "Running a language model")
                defer { activity.end() }
            #endif
            return try await withError { errors in
                try await body(Work(errors: errors))
            }
        }
        job.onInterrupt { task.cancel() }
        do {
            let value = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            // Cancelled streams end without an error; say why this one did.
            if job.wasInterrupted { throw GPUWorkInterrupted() }
            return value
        } catch {
            throw job.wasInterrupted ? GPUWorkInterrupted() : error
        }
    }

    /// For background jobs that nobody is waiting on: repeats `operation`
    /// after the app returns instead of failing.
    func performWhenActive<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        while true {
            await waitUntilResumed()
            try Task.checkCancellation()
            do {
                return try await operation()
            } catch is GPUWorkInterrupted {
                continue
            }
        }
    }

    // MARK: - App lifecycle

    /// Cancels all work and blocks until it has left the GPU, at most for
    /// `timeout`. Blocking is deliberate: iOS allows GPU submissions only
    /// until the "did enter background" callback returns. Returns false when
    /// some work is still running.
    @discardableResult
    func suspend(waitingUpTo timeout: TimeInterval = 2) -> Bool {
        condition.lock()
        if !suspended {
            suspended = true
            suspensions += 1
        }
        let running = Array(jobs.values)
        condition.unlock()

        for job in running { job.interrupt() }

        let deadline = Date(timeIntervalSinceNow: timeout)
        condition.lock()
        while !jobs.isEmpty, condition.wait(until: deadline) {}
        defer { condition.unlock() }
        return jobs.isEmpty
    }

    func resume() {
        let waiters = condition.withLock {
            suspended = false
            defer { resumeWaiters.removeAll() }
            return Array(resumeWaiters.values)
        }
        for waiter in waiters { waiter.resume() }
    }

    /// Returns at once in the foreground, otherwise when the app is back or
    /// the calling task is cancelled.
    func waitUntilResumed() async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let runNow = condition.withLock {
                    if !suspended || Task.isCancelled { return true }
                    resumeWaiters[id] = continuation
                    return false
                }
                if runNow { continuation.resume() }
            }
        } onCancel: {
            condition.withLock { resumeWaiters.removeValue(forKey: id) }?.resume()
        }
    }

    // MARK: - Bookkeeping

    private func begin(_ job: Job) -> Bool {
        condition.withLock {
            guard !suspended else { return false }
            jobs[ObjectIdentifier(job)] = job
            return true
        }
    }

    private func end(_ job: Job) {
        condition.withLock {
            jobs[ObjectIdentifier(job)] = nil
            condition.broadcast()
        }
    }
}
