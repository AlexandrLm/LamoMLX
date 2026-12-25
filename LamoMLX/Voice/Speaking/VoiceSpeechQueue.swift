import Foundation

/// Plays lines strictly in order while the next one is already being
/// synthesized. Knows nothing about audio: rendering and playback come from
/// outside.
///
/// A held queue prepares its first lines but stays silent: the answer to a
/// phrase that may not be over yet is ready the moment it is.
@MainActor
final class VoiceSpeechQueue<Audio: Sendable> {
    typealias Render = @MainActor (String) async throws -> Audio
    typealias Play = @MainActor (Audio) async throws -> Void

    /// The line with this number is being heard.
    var onLineStarted: (Int) -> Void = { _ in }

    private let render: Render
    private let play: Play
    private var lines: AsyncStream<String>.Continuation?
    private var worker: Task<Void, Never>?
    private var completion: (() -> Void)?
    private var isHeld: Bool
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(isHeld: Bool = false, render: @escaping Render, play: @escaping Play) {
        self.isHeld = isHeld
        self.render = render
        self.play = play
    }

    var isActive: Bool { worker != nil }

    func add(_ line: String) {
        if lines == nil { start() }
        lines?.yield(line)
    }

    /// Lets a held queue be heard.
    func release() {
        isHeld = false
        let waiting = waiting
        self.waiting = []
        waiting.forEach { $0.resume() }
    }

    /// No more lines will come; `completion` runs after the last one was
    /// played, and never after `stop()`.
    func finish(_ completion: @escaping () -> Void) {
        guard let lines else {
            completion()
            return
        }
        self.completion = completion
        lines.finish()
    }

    func stop() {
        completion = nil
        lines?.finish()
        lines = nil
        worker?.cancel()
        worker = nil
        release()
    }

    private func start() {
        let (stream, continuation) = AsyncStream<String>.makeStream()
        lines = continuation
        worker = Task { [weak self] in
            var playback: Task<Void, any Error>?
            var number = 0
            for await line in stream {
                guard let self, !Task.isCancelled else { break }
                // One line ahead is enough to leave no gaps.
                let previous = playback
                let index = number
                number += 1
                guard let audio = try? await self.render(line), !Task.isCancelled else { continue }
                _ = await Self.result(of: previous)
                await self.waitForRelease()
                guard !Task.isCancelled else { break }
                playback = Task {
                    self.onLineStarted(index)
                    try await self.play(audio)
                }
            }
            _ = await Self.result(of: playback)
            guard let self, !Task.isCancelled else { return }
            await self.waitForRelease()
            guard !Task.isCancelled else { return }
            self.worker = nil
            self.lines = nil
            let completion = self.completion
            self.completion = nil
            completion?()
        }
    }

    private func waitForRelease() async {
        guard isHeld else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Waits for a line, and stops it when the queue is stopped.
    private static func result(
        of playback: Task<Void, any Error>?
    ) async -> Result<Void, any Error>? {
        await withTaskCancellationHandler {
            await playback?.result
        } onCancel: {
            playback?.cancel()
        }
    }
}
