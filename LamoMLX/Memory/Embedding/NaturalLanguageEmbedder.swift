import Foundation
import NaturalLanguage

/// Cheap on-device fallback. It is never used as the primary semantic channel
/// or for deduplication, and it refuses languages without a sentence embedding
/// instead of mixing vector spaces.
nonisolated struct NaturalLanguageEmbedder: Sendable {
    let language: NLLanguage
    let modelID: String
    let dimension: Int

    static func make(for text: String) -> NaturalLanguageEmbedder? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        var candidates: [NLLanguage] = []
        if let dominant = recognizer.dominantLanguage {
            candidates.append(dominant)
        }
        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
            .sorted { $0.value > $1.value }
            .map(\.key)
        for language in hypotheses where !candidates.contains(language) {
            candidates.append(language)
        }
        for language in candidates {
            guard let embedding = NLEmbedding.sentenceEmbedding(for: language) else {
                continue
            }
            return NaturalLanguageEmbedder(
                language: language,
                modelID: "NLEmbedding.\(language.rawValue)",
                dimension: embedding.dimension)
        }
        return nil
    }

    func embed(_ text: String) -> [Float]? {
        guard let embedding = NLEmbedding.sentenceEmbedding(for: language),
            let vector = embedding.vector(for: text)
        else { return nil }
        let floats = vector.map(Float.init)
        return MemoryVectorCodec.normalized(floats)
    }
}
