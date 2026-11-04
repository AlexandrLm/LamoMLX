import Foundation
import HuggingFace
import Observation

/// Tracks which checkpoints are already in the Hugging Face cache and owns
/// downloads started from Settings. The active model itself lives in
/// `ChatModel`; this type only manages files on disk.
@MainActor
@Observable
final class ModelLibrary {
    enum ModelState: Equatable {
        case notDownloaded
        case downloading(Double)
        case downloaded
        /// Some cache files exist, but the checkpoint is incomplete.
        case partial
    }

    private static let baseRequiredFiles = [
        "config.json",
        "tokenizer.json",
        "tokenizer_config.json",
        // The LFM3 checkpoints keep the template beside the tokenizer instead
        // of embedding it in `tokenizer_config.json`.
        "chat_template.jinja",
        "model.safetensors",
    ]

    /// Vision checkpoints add the image processor settings and keep the tower
    /// in a separate bf16 sidecar. Loading fails without either file.
    private static func requiredFiles(for model: ModelVariant) -> [String] {
        model.supportsImages
            ? baseRequiredFiles + ["processor_config.json", "optiq_vision.safetensors"]
            : baseRequiredFiles
    }

    /// Root-level JSON, weights and the chat template. Auxiliary model-card
    /// files are not needed to run inference and would only waste space.
    private static let downloadPatterns = ["*.json", "*.safetensors", "*.jinja", "*.model"]

    private(set) var states: [String: ModelState] = [:]
    private(set) var activeDownloadID: String?
    var errorMessage: String?

    private let models: [ModelVariant]
    private let client = HubClient()
    private let cache = HubCache.default

    init() {
        models = ModelCatalog.variants
        refresh()
    }

    func status(for model: ModelVariant) -> ModelState {
        states[model.id] ?? .notDownloaded
    }

    func isDownloaded(_ model: ModelVariant) -> Bool {
        if case .downloaded = status(for: model) {
            return true
        }
        return false
    }

    func hasCachedData(_ model: ModelVariant) -> Bool {
        switch status(for: model) {
        case .downloaded, .partial:
            return true
        default:
            return false
        }
    }

    /// Re-checks the cache. Safe to call when Settings opens, after a model
    /// was downloaded by the engine, or after returning from the background.
    func refresh() {
        for model in models where model.id != activeDownloadID {
            states[model.id] = Self.cacheStatus(for: model)
        }
    }

    func download(_ model: ModelVariant) {
        guard activeDownloadID == nil, !isDownloaded(model) else { return }
        guard let repoID = Repo.ID(rawValue: model.id) else {
            errorMessage = "Некорректный идентификатор модели."
            return
        }

        errorMessage = nil
        activeDownloadID = model.id
        states[model.id] = .downloading(0)

        Task {
            do {
                _ = try await client.downloadSnapshot(
                    of: repoID,
                    revision: "main",
                    matching: Self.downloadPatterns,
                    progressHandler: { progress in
                        let fraction = progress.fractionCompleted
                        Task { @MainActor in
                            self.updateDownload(modelID: model.id, fraction: fraction)
                        }
                    }
                )

                activeDownloadID = nil
                let state = Self.cacheStatus(for: model)
                states[model.id] = state
                if state != .downloaded {
                    errorMessage = "Скачивание завершилось, но не все файлы модели на месте. Попробуйте ещё раз."
                }
            } catch {
                activeDownloadID = nil
                states[model.id] = Self.cacheStatus(for: model)
                errorMessage = error.localizedDescription
            }
        }
    }

    func delete(_ model: ModelVariant) throws {
        guard activeDownloadID != model.id else { return }
        guard let repoID = Repo.ID(rawValue: model.id) else { return }

        let manager = FileManager.default
        for directory in [
            cache.repoDirectory(repo: repoID, kind: .model),
            cache.metadataDirectory(repo: repoID, kind: .model),
        ] where manager.fileExists(atPath: directory.path) {
            try manager.removeItem(at: directory)
        }

        states[model.id] = .notDownloaded
    }

    func clearError() {
        errorMessage = nil
    }

    private func updateDownload(modelID: String, fraction: Double) {
        guard activeDownloadID == modelID else { return }
        let clamped = min(max(fraction, 0), 0.99)
        states[modelID] = .downloading(clamped)
    }

    private static func cacheStatus(for model: ModelVariant) -> ModelState {
        guard let repoID = Repo.ID(rawValue: model.id) else {
            return .notDownloaded
        }

        let cache = HubCache.default
        let repoDirectory = cache.repoDirectory(repo: repoID, kind: .model)
        let hasCacheData = FileManager.default.fileExists(atPath: repoDirectory.path)

        let requiredFiles = Self.requiredFiles(for: model)
        let hasMainSnapshot = requiredFiles.allSatisfy { filename in
            cache.cachedFilePath(
                repo: repoID,
                kind: .model,
                revision: "main",
                filename: filename
            ) != nil
        }
        if hasMainSnapshot {
            return .downloaded
        }

        // Fall back to any snapshot when refs/main is missing, for example
        // after a download made with an explicit revision.
        let snapshots = cache.snapshotsDirectory(repo: repoID, kind: .model)
        guard
            let commits = try? FileManager.default.contentsOfDirectory(
                at: snapshots,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        else {
            return hasCacheData ? .partial : .notDownloaded
        }

        for commit in commits {
            let isDirectory = try? commit.resourceValues(forKeys: [.isDirectoryKey]).isDirectory
            guard isDirectory == true else { continue }

            let complete = requiredFiles.allSatisfy { filename in
                FileManager.default.fileExists(
                    atPath: commit.appendingPathComponent(filename).path)
            }
            if complete {
                return .downloaded
            }
        }

        return hasCacheData ? .partial : .notDownloaded
    }
}
