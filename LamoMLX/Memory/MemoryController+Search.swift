import Foundation

extension MemoryController {
    // MARK: - Search

    /// Single read entry point for the memory tool. Keyword matches work
    /// without the embedding model; when one semantic channel is ready, cosine
    /// similarity is blended in. Nothing here is added to the prompt.
    func search(
        query: String,
        limit: Int = 8,
        now: Date = Date()
    ) async -> [MemorySearchResult] {
        guard let retriever = self.retriever else { return [] }
        let response = await retriever.search(
            query: query,
            limit: limit,
            now: now,
            primaryReady: embeddingState == .ready,
            primaryModelID: settings.embeddingModelID)
        lastSearchDiagnostics = response.diagnostics
        if response.diagnostics.mode == .embeddingGemma {
            touchEmbedding()
        }
        return response.results
    }

    private func touchEmbedding() {
        embeddingState = .ready
        scheduleIdleUnload()
    }
}
