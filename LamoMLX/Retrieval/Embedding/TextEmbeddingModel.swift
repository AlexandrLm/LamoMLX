import Foundation
import HuggingFace

/// Identity and on-disk layout of the primary embedding checkpoint. The
/// service never downloads implicitly during retrieval: a missing model falls
/// back to NaturalLanguage/FTS5 until the user asks for the download.
nonisolated enum MemoryEmbeddingModel {
    static let repositoryID = "mlx-community/embeddinggemma-2-8bit"
    static let displayName = "EmbeddingGemma 2 · 8-bit"
    static let approximateBytes: Int64 = 1_266_408_941
    static let fullDimension = 768
    static let requiredFiles = [
        "config.json",
        "tokenizer.json",
        "tokenizer_config.json",
        "model.safetensors",
    ]
    static let downloadPatterns = ["*.safetensors", "*.json", "*.jinja"]

    /// Resolves the cached snapshot without contacting the network. Returns
    /// nil until every required file is present, so a partial download does not
    /// look like a usable model.
    static func cachedDirectory(
        modelID: String = repositoryID,
        fileManager: FileManager = .default
    ) -> URL? {
        guard let repo = Repo.ID(rawValue: modelID) else { return nil }
        let cache = HubCache.default
        var candidates: [URL] = []
        if let revision = cache.resolveRevision(repo: repo, kind: .model, ref: "main"),
            let directory = try? cache.snapshotPath(
                repo: repo, kind: .model, commitHash: revision)
        {
            candidates.append(directory)
        }
        if let snapshots = try? fileManager.contentsOfDirectory(
            at: cache.snapshotsDirectory(repo: repo, kind: .model),
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles])
        {
            candidates.append(
                contentsOf: snapshots.sorted {
                    let left =
                        (try? $0.resourceValues(forKeys: [.contentModificationDateKey])
                            .contentModificationDate) ?? .distantPast
                    let right =
                        (try? $1.resourceValues(forKeys: [.contentModificationDateKey])
                            .contentModificationDate) ?? .distantPast
                    return left > right
                })
        }
        return candidates.first { directory in
            requiredFiles.allSatisfy { file in
                fileManager.fileExists(atPath: directory.appendingPathComponent(file).path)
            }
        }
    }

    static func isDownloaded(modelID: String = repositoryID) -> Bool {
        cachedDirectory(modelID: modelID) != nil
    }
}
