import Foundation
import NaturalLanguage

/// Cuts a streaming answer into sentences, so speech can start while the
/// model is still writing.
nonisolated struct VoiceSentenceSplitter {
    /// Shorter pieces ("Да.") are spoken together with the next sentence:
    /// separate synthesis of one word sounds clipped.
    static let minimumLength = 16

    private var pending = ""

    /// Returns the sentences that are certainly complete. The last one is
    /// held back: "3." may still become "3.5".
    mutating func add(_ chunk: String) -> [String] {
        pending += chunk
        var ranges: [Range<String.Index>] = []
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = pending
        tokenizer.enumerateTokens(in: pending.startIndex..<pending.endIndex) { range, _ in
            ranges.append(range)
            return true
        }
        guard ranges.count > 1 else { return [] }

        var sentences: [String] = []
        var start = pending.startIndex
        for range in ranges.dropLast() {
            let text = pending[start..<range.upperBound]
            guard text.trimmingCharacters(in: .whitespacesAndNewlines).count >= Self.minimumLength
            else { continue }
            sentences.append(String(text))
            start = range.upperBound
        }
        pending = String(pending[start...])
        return sentences
    }

    /// The rest, when the model has finished.
    mutating func finish() -> String? {
        defer { pending = "" }
        let rest = pending.trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : rest
    }
}

/// The part of a streaming answer that should be heard: complete sentences
/// without markup and without reasoning.
nonisolated struct SpokenAnswer {
    private var splitter = VoiceSentenceSplitter()
    private var ready: [String] = []
    private var skippedReasoning = false

    /// Returns true when what was said so far turned out to be reasoning: a
    /// small model sometimes closes a `<think>` it never opened.
    mutating func add(_ chunk: String, answerSoFar raw: String) -> Bool {
        if !skippedReasoning, let tag = raw.range(of: "</think>") {
            skippedReasoning = true
            splitter = VoiceSentenceSplitter()
            ready = splitter.add(String(raw[tag.upperBound...]))
            return true
        }
        ready += splitter.add(chunk)
        return false
    }

    mutating func finish() {
        if let rest = splitter.finish() { ready.append(rest) }
    }

    mutating func takeSentences(or fallback: String? = nil) -> [String] {
        defer { ready = [] }
        let sentences = ready.map(VoiceSpeechText.clean).filter { !$0.isEmpty }
        return sentences.isEmpty ? [fallback].compactMap { $0 } : sentences
    }
}

/// Plays lines strictly in order while the next one is already being
/// synthesized. Knows nothing about audio: rendering and playback come from
/// outside.
@MainActor
final class VoiceSpeechQueue<Audio: Sendable> {
    typealias Render = @MainActor (String) async throws -> Audio
    typealias Play = @MainActor (Audio) async throws -> Void

    private let render: Render
    private let play: Play
    private var lines: AsyncStream<String>.Continuation?
    private var worker: Task<Void, Never>?
    private var completion: (() -> Void)?

    init(render: @escaping Render, play: @escaping Play) {
        self.render = render
        self.play = play
    }

    var isActive: Bool { worker != nil }

    func add(_ line: String) {
        if lines == nil { start() }
        lines?.yield(line)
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
    }

    private func start() {
        let (stream, continuation) = AsyncStream<String>.makeStream()
        lines = continuation
        worker = Task { [weak self] in
            var playback: Task<Void, any Error>?
            for await line in stream {
                guard let self, !Task.isCancelled else { break }
                // One line ahead is enough to leave no gaps.
                let previous = playback
                guard let audio = try? await self.render(line), !Task.isCancelled else { continue }
                _ = await Self.result(of: previous)
                guard !Task.isCancelled else { break }
                playback = Task { try await self.play(audio) }
            }
            _ = await Self.result(of: playback)
            guard let self, !Task.isCancelled else { return }
            self.worker = nil
            self.lines = nil
            let completion = self.completion
            self.completion = nil
            completion?()
        }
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
