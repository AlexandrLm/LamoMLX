import Foundation

/// Runs one utility completion on the already-loaded LFM3 and turns the output
/// into validated candidates. It never touches the primary chat session.
nonisolated struct MemoryExtractor {
    let engine: any InferenceEngineProtocol

    func extract(from messages: [ChatMessage]) async throws -> [MemoryExtractionCandidate] {
        let relevant = messages.filter { message in
            !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard relevant.contains(where: { $0.role == .user }) else { return [] }
        let output = try await engine.complete(
            prompt: MemoryExtractionPrompt.prompt(for: relevant),
            maxTokens: MemoryExtraction.maxTokens)
        let parsed = MemoryExtractionParser.parse(output)
        return parsed.filter { candidate in
            // Automatic extraction never stores sensitive categories, even
            // when the model ignored the instruction.
            guard !MemoryPrivacyFilter.isSensitive(candidate.text) else { return false }
            guard !MemoryPrivacyFilter.isSensitive(candidate.quote) else { return false }
            // The quote must exist in the turn it claims to summarize. Compare
            // normalized text so punctuation and whitespace differences do not
            // reject a genuine quote.
            let quote = MemoryTextNormalizer.normalize(candidate.quote)
            guard !quote.isEmpty else { return false }
            return relevant.contains { message in
                MemoryTextNormalizer.normalize(message.text).contains(quote)
            }
        }
    }
}
