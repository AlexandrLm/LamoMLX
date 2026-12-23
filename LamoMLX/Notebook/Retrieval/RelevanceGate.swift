import Foundation

/// The best evidence that the sources answer the question.
nonisolated struct RelevanceSignals: Sendable, Equatable {
    var gemmaCosine: Double?
    var systemCosine: Double?
    /// Share of the question's informative stems found in one passage.
    var coverage = 0.0
    var rerank: Double?
    var hasStems = false
    var hasCandidates = false
}

/// Decides whether to ask the model at all. It only stops questions about
/// something else entirely: a question next to the topic looks exactly like
/// an answerable one here, and the model has to say "not in the sources".
///
/// The numbers come from `--notebook-eval` (`Benchmarks/notebook/README.md`):
/// - Gemma: unrelated questions reach 0.608, answerable ones start at 0.630.
/// - The system embeddings give 0.8–0.99 to everything, so they rank passages
///   and have no say here.
/// - The reranker gives under 0.12 to one answerable question in six, so its
///   score lets a question through and never stops one.
nonisolated struct RelevanceGate: Sendable, Equatable {
    var gemmaCosine = 0.61
    var rerank = 0.5
    /// Enough on its own.
    var coverage = 0.5
    /// Enough when there is no Gemma to ask: about one shared word in five.
    var coverageWithoutGemma = 0.15

    static let standard = RelevanceGate()

    func passes(_ signals: RelevanceSignals) -> Bool {
        guard signals.hasCandidates else { return false }
        if signals.coverage >= coverage { return true }
        if let score = signals.rerank, score >= rerank { return true }
        if let cosine = signals.gemmaCosine { return cosine >= gemmaCosine }
        // No usable words: there is nothing to judge by.
        return !signals.hasStems || signals.coverage >= coverageWithoutGemma
    }
}
