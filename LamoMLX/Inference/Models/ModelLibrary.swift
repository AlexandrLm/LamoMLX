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
        "model.safetensors",
    ]

    /// Some checkpoints ship `chat_template.jinja` beside the tokenizer (LFM3,
    /// most MLX conversions), while others embed the template in
    /// `tokenizer_config.json` (Nanbeige, Qwen, MiniCPM5). Accept either.
    static func hasChatTemplate(in directory: URL) -> Bool {
        let manager = FileManager.default
        let jinja = directory.appendingPathComponent("chat_template.jinja")
        if manager.fileExists(atPath: jinja.path),
            let text = try? String(contentsOf: jinja, encoding: .utf8),
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return true
        }

        let configURL = directory.appendingPathComponent("tokenizer_config.json")
        guard let data = try? Data(contentsOf: configURL),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let template = json["chat_template"]
        else { return false }

        if let text = template as? String {
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if let list = template as? [Any] { return !list.isEmpty }
        if let dict = template as? [String: Any] { return !dict.isEmpty }
        return false
    }

    /// Vision checkpoints add the image processor settings. OptiQ keeps the
    /// bf16 tower in a separate sidecar; the official MLX conversions pack it
    /// into `model.safetensors`.
    private static func requiredFiles(for model: ModelVariant) -> [String] {
        baseRequiredFiles + model.extraRequiredFiles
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
    private var downloadTask: Task<Void, Never>?
    /// Avoids republishing the same progress value and hammering the UI.
    private var lastProgress: [String: Double] = [:]
    #if DEBUG
        /// Previews pin a fixed cache state; `refresh()` must not overwrite it.
        private var isPreviewStub = false
    #endif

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
        #if DEBUG
            if isPreviewStub { return }
        #endif
        for model in models where model.id != activeDownloadID {
            states[model.id] = Self.cacheStatus(for: model)
        }
    }

    func download(_ model: ModelVariant) {
        guard activeDownloadID == nil, !isDownloaded(model) else { return }
        guard !ModelActivity.isEngineLoading else {
            errorMessage = String(localized: "Сначала дождитесь загрузки модели в чат.")
            return
        }
        guard let repoID = Repo.ID(rawValue: model.id) else {
            errorMessage = String(localized: "Некорректный идентификатор модели.")
            return
        }

        errorMessage = nil
        activeDownloadID = model.id
        ModelActivity.libraryDownloadID = model.id
        states[model.id] = .downloading(0)
        lastProgress[model.id] = 0

        downloadTask = Task {
            do {
                _ = try await client.downloadSnapshot(
                    of: repoID,
                    revision: model.revision ?? "main",
                    matching: Self.downloadPatterns,
                    progressHandler: { progress in
                        let fraction = progress.fractionCompleted
                        Task { @MainActor in
                            self.updateDownload(modelID: model.id, fraction: fraction)
                        }
                    }
                )

                guard activeDownloadID == model.id else { return }
                activeDownloadID = nil
                if ModelActivity.libraryDownloadID == model.id {
                    ModelActivity.libraryDownloadID = nil
                }
                downloadTask = nil
                lastProgress[model.id] = nil
                let state = Self.cacheStatus(for: model)
                states[model.id] = state
                if state != .downloaded {
                    errorMessage = String(localized: "Скачивание завершилось, но не все файлы модели на месте. Попробуйте ещё раз.")
                }
            } catch {
                guard activeDownloadID == model.id else { return }
                activeDownloadID = nil
                if ModelActivity.libraryDownloadID == model.id {
                    ModelActivity.libraryDownloadID = nil
                }
                downloadTask = nil
                lastProgress[model.id] = nil
                states[model.id] = Self.cacheStatus(for: model)
                if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// Stops the active snapshot download. Files already fetched stay in the
    /// cache, so a later download resumes from them.
    func cancelDownload() {
        guard let id = activeDownloadID else { return }
        downloadTask?.cancel()
        downloadTask = nil
        activeDownloadID = nil
        if ModelActivity.libraryDownloadID == id {
            ModelActivity.libraryDownloadID = nil
        }
        lastProgress[id] = nil
        if let model = models.first(where: { $0.id == id }) {
            states[id] = Self.cacheStatus(for: model)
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
        let previous = lastProgress[modelID] ?? 0
        guard clamped >= 1 || clamped - previous >= 0.01 else { return }
        lastProgress[modelID] = clamped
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
        let metadataFiles = requiredFiles.filter { $0 != "model.safetensors" }

        let revision = model.revision ?? "main"
        if let configPath = cache.cachedFilePath(
            repo: repoID,
            kind: .model,
            revision: revision,
            filename: "config.json"
        ) {
            let snapshot = configPath.deletingLastPathComponent()
            let manager = FileManager.default
            let hasMetadata = metadataFiles.allSatisfy {
                manager.fileExists(atPath: snapshot.appendingPathComponent($0).path)
            }
            if hasMetadata, Self.hasChatTemplate(in: snapshot),
                Self.hasCompleteWeights(in: snapshot)
            {
                return .downloaded
            }
        }

        // Legacy fallback for unpinned checkpoints when refs/main is missing.
        // A pinned variant must resolve its exact commit snapshot.
        if model.revision == nil {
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

                let complete = metadataFiles.allSatisfy { filename in
                    FileManager.default.fileExists(
                        atPath: commit.appendingPathComponent(filename).path)
                }
                if complete, Self.hasChatTemplate(in: commit),
                    Self.hasCompleteWeights(in: commit)
                {
                    return .downloaded
                }
            }
        }

        return hasCacheData ? .partial : .notDownloaded
    }

    /// Accepts both a single `model.safetensors` and a sharded checkpoint with
    /// `model.safetensors.index.json` plus every shard it references.
    private static func hasCompleteWeights(in directory: URL) -> Bool {
        let manager = FileManager.default
        let direct = directory.appendingPathComponent("model.safetensors")
        if manager.fileExists(atPath: direct.path) { return true }

        let indexURL = directory.appendingPathComponent("model.safetensors.index.json")
        guard let data = try? Data(contentsOf: indexURL),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let map = json["weight_map"] as? [String: String]
        else { return false }

        let shards = Set(map.values)
        return !shards.isEmpty
            && shards.allSatisfy {
                manager.fileExists(atPath: directory.appendingPathComponent($0).path)
            }
    }
}

#if DEBUG
    extension ModelLibrary {
        /// Library that reports the given checkpoints as downloaded, for previews.
        static func preview(downloaded ids: Set<String>) -> ModelLibrary {
            let library = ModelLibrary()
            library.isPreviewStub = true
            for variant in library.models {
                library.states[variant.id] = ids.contains(variant.id) ? .downloaded : .notDownloaded
            }
            return library
        }
    }
#endif
