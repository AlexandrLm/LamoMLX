import Foundation
import HuggingFace
import MLX
import MLXLMCommon
import MLXRerankers

#if os(iOS)
    import os
#endif

/// Optional cross-encoder that re-scores the top retrieval candidates.
/// Qwen3-Reranker-0.6B reads the question and the passage together, which
/// fixes most "right words, wrong meaning" hits of FTS and embeddings. It is
/// downloaded only from the notebook settings and loaded on first use.
actor RerankerService: PassageReranking {
    static let shared = RerankerService()

    nonisolated static let repositoryID = "mlx-community/Qwen3-Reranker-0.6B-4bit"
    /// Pinned so a re-upload cannot change scores under the tuned thresholds.
    nonisolated static let revision = "5f324548f1d20c2b5a450f126fc6ef2fb1126524"
    nonisolated static let approximateBytes: Int64 = 347_000_000
    nonisolated static let requiredFiles = ["config.json", "tokenizer.json", "tokenizer_config.json"]
    nonisolated static let downloadPatterns = ["*.safetensors", "*.json", "*.jinja"]
    /// Model-facing; English per the project rule.
    nonisolated static let instruction =
        "Given a question about a user's documents, judge whether the passage contains information that answers it."
    /// Candidates per call: enough to reorder the fused list, few enough to
    /// keep the extra latency under a second on a phone.
    nonisolated static let maxCandidates = 16
    nonisolated static let maxPassageCharacters = 1_600

    private var container: RerankerContainer?
    private var loadTask: Task<RerankerContainer, Error>?
    private var idleUnload: Task<Void, Never>?

    nonisolated static func cachedDirectory() -> URL? {
        guard let repo = Repo.ID(rawValue: repositoryID) else { return nil }
        let cache = HubCache.default
        guard
            let directory = try? cache.snapshotPath(
                repo: repo, kind: .model, commitHash: revision)
        else { return nil }
        let manager = FileManager.default
        let complete =
            requiredFiles.allSatisfy {
                manager.fileExists(atPath: directory.appendingPathComponent($0).path)
            }
            && ((try? manager.contentsOfDirectory(atPath: directory.path)) ?? [])
                .contains { $0.hasSuffix(".safetensors") }
        return complete ? directory : nil
    }

    nonisolated static func isDownloaded() -> Bool {
        cachedDirectory() != nil
    }

    func download(progress: @Sendable @escaping (Double) -> Void) async throws {
        _ = try await HubDownloader().download(
            id: Self.repositoryID, revision: Self.revision, matching: Self.downloadPatterns,
            useLatest: false,
            progressHandler: { update in progress(min(max(update.fractionCompleted, 0), 1)) })
        guard Self.isDownloaded() else { throw RetrievalError.modelNotDownloaded }
    }

    var isLoaded: Bool { container != nil }

    func scores(query: String, passages: [String]) async throws -> [Double] {
        guard !passages.isEmpty else { return [] }
        let model = try await loadIfNeeded()
        let documents = passages.map { String($0.prefix(Self.maxPassageCharacters)) }
        let response = try await GPUWorkGate.shared.perform { _ in
            try await model.scores(
                query: query, documents: documents,
                instruction: model.isInstructionAware ? Self.instruction : nil,
                options: RerankExecutionOptions(maxBatchSize: 4))
        }
        var result = Array(repeating: 0.0, count: passages.count)
        for item in response.results where result.indices.contains(item.index) {
            result[item.index] = Self.normalized(item.score, kind: response.scoreKind)
        }
        scheduleIdleUnload()
        return result
    }

    nonisolated static func normalized(_ score: Double, kind: RerankScoreKind) -> Double {
        switch kind {
        case .normalizedRelevance: min(max(score, 0), 1)
        case .cosineSimilarity: min(max((score + 1) / 2, 0), 1)
        case .logit: 1 / (1 + exp(-score))
        }
    }

    private func loadIfNeeded() async throws -> RerankerContainer {
        MLXMemoryPolicy.apply()
        if let container { return container }
        if let loadTask { return try await loadTask.value }
        guard let directory = Self.cachedDirectory() else {
            throw RetrievalError.modelNotDownloaded
        }
        #if os(iOS)
            let available = os_proc_available_memory()
            if available > 0, available < 900_000_000 {
                throw RetrievalError.insufficientMemory
            }
        #endif
        let task = Task {
            try await GPUWorkGate.shared.perform { _ in
                try await RerankerModelFactory.shared.loadContainer(
                    from: directory, using: HuggingFaceTokenizerLoader(),
                    family: .qwen3Reranker)
            }
        }
        loadTask = task
        defer { loadTask = nil }
        let loaded = try await task.value
        container = loaded
        return loaded
    }

    /// The reranker is small but not free: drop it after a minute without
    /// questions so the chat model keeps its memory.
    private func scheduleIdleUnload() {
        idleUnload?.cancel()
        idleUnload = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    func unload() {
        idleUnload?.cancel()
        idleUnload = nil
        guard container != nil else { return }
        container = nil
        Memory.clearCache()
    }
}
