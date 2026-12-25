import Foundation
import HuggingFace

/// Identity and on-disk layout of the primary embedding checkpoint. The
/// service never downloads implicitly during retrieval: a missing model falls
/// back to NaturalLanguage/FTS5 until the user asks for the download.
nonisolated enum TextEmbeddingModel {
    /// The text encoder of EmbeddingGemma 2, without the audio and vision
    /// parts. 5 bits find the same passages as 8 (SciFact 85.32 and 85.27).
    /// The vectors differ a little, so every build is its own vector space.
    static let builds = [
        ModelBuild(
            repositoryID: "alexLam03/EmbeddingGemma2-text-5bit-mlx",
            revision: "20edf69a46d2b82d9edc1f95f59f33d761d4de79", bytes: 200_200_000),
        ModelBuild(
            repositoryID: "alexLam03/EmbeddingGemma2-8bit-mlx",
            revision: "fc6b695c8a931b07e585528c1a75187fcb5ae962", bytes: 320_300_000),
    ]
    static var active: ModelBuild {
        ModelBuild.active(of: builds) { isDownloaded(modelID: $0.repositoryID) }
    }
    static var repositoryID: String { active.repositoryID }
    static var approximateBytes: Int64 { active.bytes }
    static let fullDimension = 768
    static let requiredFiles = [
        "config.json",
        "tokenizer.json",
        "tokenizer_config.json",
        "model.safetensors",
    ]
    /// Only the text weights and metadata. The 8-bit repository also has
    /// `model-audio` and `model-vision` files; they are never matched.
    static let downloadPatterns = ["model.safetensors", "*.json", "*.jinja"]

    /// Resolves the cached snapshot without contacting the network. Returns
    /// nil until every required file is present, so a partial download does not
    /// look like a usable model.
    static func cachedDirectory(
        modelID: String,
        fileManager: FileManager = .default
    ) -> URL? {
        guard let repo = Repo.ID(rawValue: modelID) else { return nil }
        let cache = HubCache.default
        var candidates: [URL] = []
        if let build = builds.first(where: { $0.repositoryID == modelID }),
            let directory = try? cache.snapshotPath(
                repo: repo, kind: .model, commitHash: build.revision)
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

    static func isDownloaded(modelID: String) -> Bool {
        cachedDirectory(modelID: modelID) != nil
    }
}
