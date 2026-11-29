import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct MemoryExtractionGroundingTests {
    @Test func assistantOnlyQuoteIsRejected() async throws {
        let engine = FixedCompletionEngine(
            output: "semantic|user|likes|MLX|0.8|0.8|MLX is fast")
        let messages = [
            ChatMessage(role: .user, text: "Привет, как дела?"),
            ChatMessage(role: .assistant, text: "MLX is fast"),
        ]

        let outcome = try await MemoryExtractor(engine: engine).extract(from: messages)
        #expect(outcome.candidates.isEmpty)
        #expect(outcome.droppedQuotes == 1)
    }

    @Test func userQuoteIsAccepted() async throws {
        let engine = FixedCompletionEngine(
            output: "semantic|user|likes|MLX|0.8|0.8|MLX is fast")
        let messages = [
            ChatMessage(role: .user, text: "I think MLX is fast for local inference."),
            ChatMessage(role: .assistant, text: "MLX is fast"),
        ]

        let outcome = try await MemoryExtractor(engine: engine).extract(from: messages)
        #expect(outcome.candidates.count == 1)
        #expect(outcome.candidates.first?.sourceMessageID == messages[0].id)
        #expect(outcome.droppedQuotes == 0)
    }

    @Test func transcriptKeepsNewestLinesWithinBudget() {
        let filler = String(repeating: "x", count: 400)
        let messages = (0..<20).map { index in
            ChatMessage(
                role: index.isMultiple(of: 2) ? .user : .assistant,
                text: "сообщение \(index) \(filler)")
        }

        let transcript = MemoryExtractionPrompt.transcript(from: messages)
        #expect(transcript.count <= MemoryExtraction.maxTranscriptCharacters)
        #expect(transcript.contains("Assistant (context only):"))
        #expect(transcript.contains("сообщение 19"))
        #expect(!transcript.contains("сообщение 0"))
        #expect(
            PromptComposition.estimatedTokens(MemoryExtractionPrompt.prompt(for: transcript))
                + MemoryExtraction.maxTokens <= 2_048)
    }

    @Test func quoteFromTruncatedUserTextIsRejected() async throws {
        let old = "I live in Moscow"
        let recent = "I work on LAM"
        let long = old + String(repeating: " x", count: 2_000) + " " + recent
        let messages = [ChatMessage(role: .user, text: long)]
        let input = MemoryExtractionPrompt.transcript(from: messages)
        #expect(input.hasPrefix("User: "))
        #expect(input.hasSuffix(recent))
        #expect(!input.contains(old))

        let engine = FixedCompletionEngine(
            output: "semantic|user|lives in|Moscow|0.8|0.8|\(old)")
        let outcome = try await MemoryExtractor(engine: engine).extract(from: messages)
        #expect(outcome.candidates.isEmpty)
        #expect(outcome.droppedQuotes == 1)
    }
}

/// Returns a fixed extraction output and ignores the prompt.
private final class FixedCompletionEngine: InferenceEngineProtocol {
    let output: String

    init(output: String) {
        self.output = output
    }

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
        AsyncThrowingStream { continuation in continuation.finish() }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { output }

    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
