import Foundation
import HuggingFace

/// Identity and on-disk layout of the primary embedding checkpoint. The
/// service never downloads implicitly during retrieval: a missing model falls
/// back to NaturalLanguage/FTS5 until the user asks for the download.
nonisolated enum TextEmbeddingModel {
    /// Text-only split of mlx-community/embeddinggemma-2-8bit published as
    /// alexLam03/EmbeddingGemma2-8bit-mlx. `model.safetensors` holds only the
    /// text encoder; audio and vision weights sit in separate optional files
    /// that the app never downloads.
    static let repositoryID = "alexLam03/EmbeddingGemma2-8bit-mlx"
    /// Pinned so a re-upload cannot change the stored vectors.
    static let revision = "fc6b695c8a931b07e585528c1a75187fcb5ae962"
    static let displayName = "EmbeddingGemma 2 · 8-bit"
    /// Text encoder (288.1 MB) + tokenizer.json (32.2 MB); the optional audio
    /// and vision files are not part of the download.
    static let approximateBytes: Int64 = 320_286_310
    static let fullDimension = 768
    static let requiredFiles = [
        "config.json",
        "tokenizer.json",
        "tokenizer_config.json",
        "model.safetensors",
    ]
    /// Only the text weights and metadata. The optional `model-audio` and
    /// `model-vision` files are never matched, so they stay on the server.
    static let downloadPatterns = ["model.safetensors", "*.json", "*.jinja"]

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
        if modelID == repositoryID,
            let directory = try? cache.snapshotPath(
                repo: repo, kind: .model, commitHash: revision)
        {
            candidates.append(directory)
        }
        if let resolved = cache.resolveRevision(repo: repo, kind: .model, ref: "main"),
            let directory = try? cache.snapshotPath(
                repo: repo, kind: .model, commitHash: resolved)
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
