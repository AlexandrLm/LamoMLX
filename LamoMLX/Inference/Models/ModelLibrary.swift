import Foundation
import HuggingFace
import Observation
import os

/// Tracks which models are already on device and owns downloads started from
/// Settings. The active chat model itself lives in `ChatModel`; this type
/// only manages files on disk, including the voice-call models in
/// Application Support.
@MainActor
@Observable
final class ModelLibrary {
    nonisolated enum ModelState: Equatable, Sendable {
        case notDownloaded
        /// Waiting for the download in front of it.
        case queued
        case downloading(Double)
        case downloaded
        /// Some cache files exist, but the checkpoint is incomplete.
        case partial
    }

    /// Anything the library can download: a chat checkpoint, a drafter for one
    /// or a companion.
    nonisolated enum DownloadTarget: Hashable, Sendable {
        case variant(String)
        case companion(CompanionModel)
        case draft(DraftModel)

        var repositoryID: String {
            switch self {
            case .variant(let id): id
            case .companion(let companion): companion.repositoryID
            case .draft(let draft): draft.repositoryID
            }
        }

        /// Every repository that may hold files of the target: a companion can
        /// have an older build.
        var repositoryIDs: [String] {
            if case .companion(let companion) = self { return companion.repositoryIDs }
            return [repositoryID]
        }

        var title: String {
            switch self {
            case .variant(let id):
                ModelCatalog.variants.first { $0.id == id }?.title ?? id
            case .companion(let companion):
                companion.title
            case .draft(let draft):
                draft.title
            }
        }

        /// Survives a relaunch in the saved queue.
        var storageKey: String {
            switch self {
            case .variant(let id): "variant:\(id)"
            case .companion(let companion): "companion:\(companion.rawValue)"
            case .draft(let draft): "draft:\(draft.id)"
            }
        }

        init?(storageKey: String) {
            let parts = storageKey.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            switch parts[0] {
            case "variant" where ModelCatalog.variants.contains { $0.id == parts[1] }:
                self = .variant(parts[1])
            case "companion":
                guard let companion = CompanionModel(rawValue: parts[1]) else { return nil }
                self = .companion(companion)
            case "draft":
                guard let draft = DraftModel.withID(parts[1]) else { return nil }
                self = .draft(draft)
            default:
                return nil
            }
        }
    }

    nonisolated private static let baseRequiredFiles: [String] = [
        "config.json",
        "tokenizer.json",
        "tokenizer_config.json",
        "model.safetensors",
    ]

    /// Some checkpoints ship `chat_template.jinja` beside the tokenizer (LFM3,
    /// most MLX conversions), while others embed the template in
    /// `tokenizer_config.json` (Nanbeige, Qwen, MiniCPM5). Accept either.
    nonisolated static func hasChatTemplate(in directory: URL) -> Bool {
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
    nonisolated private static func requiredFiles(for model: ModelVariant) -> [String] {
        baseRequiredFiles + model.extraRequiredFiles
    }

    /// Root-level JSON, weights and the chat template. Auxiliary model-card
    /// files are not needed to run inference and would only waste space.
    nonisolated private static let downloadPatterns = ["*.json", "*.safetensors", "*.jinja", "*.model"]

    private(set) var states: [String: ModelState] = [:]
    private(set) var companionStates: [CompanionModel: ModelState] = [:]
    private(set) var draftStates: [DraftModel: ModelState] = [:]
    private(set) var voiceStates: [VoiceModel: ModelState] = [:]
    /// What is downloading now, if anything.
    private(set) var activeDownload: DownloadTarget? {
        didSet { if activeDownload != oldValue { saveQueue() } }
    }
    /// Waiting downloads, first in first out.
    private(set) var queue: [DownloadTarget] = [] {
        didSet { if queue != oldValue { saveQueue() } }
    }
    /// Bytes each repository takes on disk, measured from the cache.
    private(set) var diskUsage: [String: Int] = [:]
    /// Bytes each voice model takes in Application Support.
    private(set) var voiceDiskUsage: [VoiceModel: Int] = [:]
    /// Free space on the volume that holds the cache.
    private(set) var availableDiskBytes: Int?
    var errorMessage: String?
    /// Called before a voice model's files are removed so the call
    /// controller can release weights it still holds in memory.
    @ObservationIgnored var onVoiceModelUnload: ((VoiceModel) -> Void)?
    /// Called with a drafter that has just been downloaded.
    @ObservationIgnored var onDraftDownloaded: ((DraftModel) -> Void)?

    /// The chat checkpoint being downloaded, for callers that only care
    /// about chat models.
    var activeDownloadID: String? {
        if case .variant(let id) = activeDownload { return id }
        return nil
    }

    static let queueKey = "downloadQueue.v1"

    private let models: [ModelVariant]
    private let consent: DownloadConsent
    private let defaults: UserDefaults
    /// Off until the saved queue was read, and in tests.
    private var persistsQueue = false
    /// Downloads that must not use a metered connection.
    private var wiFiOnly: Set<DownloadTarget> = []
    private let cache = HubCache.default
    private var downloadTask: Task<Void, Never>?
    private var diskUsageTask: Task<Void, Never>?
    private var companionObservers: [(CompanionModel, Bool) -> Void] = []
    /// Avoids republishing the same progress value and hammering the UI.
    private var lastProgress: [DownloadTarget: Double] = [:]
    #if DEBUG
        /// Previews pin a fixed cache state; `refresh()` must not overwrite it.
        private var isPreviewStub = false
    #endif

    init(consent: DownloadConsent? = nil, defaults: UserDefaults = .standard) {
        models = ModelCatalog.variants
        self.consent = consent ?? .shared
        self.defaults = defaults
        refresh()
    }

    /// The system model has no files here: it is ready when the system says so.
    func status(for model: ModelVariant) -> ModelState {
        if model.isSystem { return Self.cacheStatus(for: model) }
        return states[model.id] ?? .notDownloaded
    }

    func status(for companion: CompanionModel) -> ModelState {
        companionStates[companion] ?? .notDownloaded
    }

    func status(for draft: DraftModel) -> ModelState {
        draftStates[draft] ?? .notDownloaded
    }

    func status(for voice: VoiceModel) -> ModelState {
        voiceStates[voice] ?? .notDownloaded
    }

    func isDownloaded(_ model: ModelVariant) -> Bool {
        if case .downloaded = status(for: model) {
            return true
        }
        return false
    }

    func isDownloaded(_ companion: CompanionModel) -> Bool {
        if case .downloaded = status(for: companion) {
            return true
        }
        return false
    }

    func isDownloaded(_ draft: DraftModel) -> Bool {
        status(for: draft) == .downloaded
    }

    func isDownloaded(_ voice: VoiceModel) -> Bool {
        status(for: voice) == .downloaded
    }

    func hasCachedData(_ model: ModelVariant) -> Bool {
        guard !model.isSystem else { return false }
        switch status(for: model) {
        case .downloaded, .partial:
            return true
        default:
            return false
        }
    }

    /// Whether a drafter has files on disk, fully or partially.
    func hasCachedData(_ draft: DraftModel) -> Bool {
        let state = status(for: draft)
        return state == .downloaded || state == .partial
    }

    /// Whether a voice model has files on disk, fully or partially.
    func hasCachedData(_ voice: VoiceModel) -> Bool {
        switch status(for: voice) {
        case .downloaded, .partial:
            return true
        case .notDownloaded, .queued, .downloading:
            return false
        }
    }

    /// Chat checkpoints that are fully on device.
    var downloadedVariants: [ModelVariant] {
        models.filter { isDownloaded($0) }
    }

    /// Everything with files left from an interrupted download.
    var partialTargets: [DownloadTarget] {
        models.filter { status(for: $0) == .partial }.map { .variant($0.id) }
            + CompanionModel.allCases.filter { status(for: $0) == .partial }.map {
                .companion($0)
            }
            + DraftModel.all.filter { status(for: $0) == .partial }.map { .draft($0) }
    }

    /// Measured bytes of a repository, or the catalog estimate until the
    /// measurement arrives.
    func diskBytes(for model: ModelVariant) -> Int {
        diskUsage[model.id] ?? (isDownloaded(model) ? model.weightsBytes : 0)
    }

    func diskBytes(for companion: CompanionModel) -> Int {
        let measured = companion.repositoryIDs.compactMap { diskUsage[$0] }
        guard measured.isEmpty else { return measured.reduce(0, +) }
        return isDownloaded(companion) ? companion.approximateBytes : 0
    }

    /// Bytes an unfinished download takes, once measured.
    func partialBytes(of target: DownloadTarget) -> Int? {
        let measured = target.repositoryIDs.compactMap { diskUsage[$0] }
        return measured.isEmpty ? nil : measured.reduce(0, +)
    }

    func diskBytes(for draft: DraftModel) -> Int {
        diskUsage[draft.repositoryID] ?? (isDownloaded(draft) ? draft.weightsBytes : 0)
    }

    func diskBytes(for voice: VoiceModel) -> Int {
        voiceDiskUsage[voice] ?? (isDownloaded(voice) ? voice.approximateBytes : 0)
    }

    /// Everything the app's models take on disk.
    var totalDiskBytes: Int {
        models.reduce(0) { total, model in
            total + (hasCachedData(model) ? diskBytes(for: model) : 0)
        }
            + CompanionModel.allCases.reduce(0) { total, companion in
                switch status(for: companion) {
                case .downloaded, .partial: total + diskBytes(for: companion)
                default: total
                }
            }
            + DraftModel.all.reduce(0) { total, draft in
                total + (hasCachedData(draft) ? diskBytes(for: draft) : 0)
            }
            + VoiceModel.allCases.reduce(0) { total, voice in
                total + (hasCachedData(voice) ? diskBytes(for: voice) : 0)
            }
    }

    /// Re-checks the cache. Safe to call when Settings opens, after a model
    /// was downloaded by the engine, or after returning from the background.
    func refresh() {
        #if DEBUG
            if isPreviewStub { return }
        #endif
        for model in models {
            let target = DownloadTarget.variant(model.id)
            guard target != activeDownload, !queue.contains(target) else { continue }
            states[model.id] = Self.cacheStatus(for: model)
        }
        for companion in CompanionModel.allCases {
            let target = DownloadTarget.companion(companion)
            guard target != activeDownload, !queue.contains(target) else { continue }
            companionStates[companion] = Self.cacheStatus(for: companion)
        }
        for draft in DraftModel.all {
            let target = DownloadTarget.draft(draft)
            guard target != activeDownload, !queue.contains(target) else { continue }
            draftStates[draft] = Self.cacheStatus(for: draft)
        }
        for voice in VoiceModel.allCases {
            voiceStates[voice] = Self.cacheStatus(for: voice)
        }
        refreshDiskUsage()
    }

    /// Measures every repository with files in the cache, off the main actor.
    func refreshDiskUsage() {
        #if DEBUG
            if isPreviewStub { return }
        #endif
        let repositories =
            models.filter { hasCachedData($0) }.map(\.id)
            + CompanionModel.allCases.filter {
                status(for: $0) == .downloaded || status(for: $0) == .partial
            }.flatMap(\.repositoryIDs)
            + DraftModel.all.filter { hasCachedData($0) }.map(\.repositoryID)
        let voiceModels = VoiceModel.allCases
        let cacheRoot = cache.cacheDirectory
        diskUsageTask?.cancel()
        diskUsageTask = Task {
            let measured = await Task.detached(priority: .utility) {
                var usage: [String: Int] = [:]
                for id in repositories {
                    guard let repo = Repo.ID(rawValue: id) else { continue }
                    let directory = HubCache.default.repoDirectory(repo: repo, kind: .model)
                    usage[id] = ModelStorage.allocatedBytes(in: directory)
                }
                var voiceUsage: [VoiceModel: Int] = [:]
                for voice in voiceModels {
                    voiceUsage[voice] = ModelStorage.allocatedBytes(in: voice.directory)
                }
                return (usage, voiceUsage, ModelStorage.availableBytes(near: cacheRoot))
            }.value
            guard !Task.isCancelled else { return }
            diskUsage = measured.0
            voiceDiskUsage = measured.1
            availableDiskBytes = measured.2
        }
    }

    // MARK: - Downloads

    func download(_ model: ModelVariant) {
        guard !model.isSystem, !isDownloaded(model) else { return }
        guard ModelActivity.engineLoadingID != model.id else {
            errorMessage = String(localized: "Эта модель уже скачивается для чата — дождитесь окончания.")
            return
        }
        guard Repo.ID(rawValue: model.id) != nil else {
            errorMessage = String(localized: "Некорректный идентификатор модели.")
            return
        }
        enqueue(.variant(model.id))
    }

    func download(_ companion: CompanionModel) {
        guard !isDownloaded(companion) else { return }
        enqueue(.companion(companion))
    }

    func download(_ draft: DraftModel) {
        guard !isDownloaded(draft) else { return }
        enqueue(.draft(draft))
    }

    private func enqueue(_ target: DownloadTarget) {
        guard activeDownload != target, !queue.contains(target) else { return }
        guard consent.needsAnswer else {
            append(target, decision: .now)
            return
        }
        Task {
            let decision = await consent.ask(
                title: target.title, bytes: expectedBytes(for: target))
            guard decision != .cancel else { return }
            append(target, decision: decision)
        }
    }

    private func append(_ target: DownloadTarget, decision: DownloadConsent.Decision) {
        guard activeDownload != target, !queue.contains(target) else { return }
        errorMessage = nil
        consent.apply(decision, to: target.repositoryID)
        if decision == .onWiFi { wiFiOnly.insert(target) } else { wiFiOnly.remove(target) }
        queue.append(target)
        setState(.queued, for: target)
        startNextDownload()
    }

    /// The download is running but the current connection is metered.
    func isWaitingForWiFi(_ target: DownloadTarget) -> Bool {
        activeDownload == target && wiFiOnly.contains(target) && consent.needsAnswer
    }

    /// Lets a download that waits for Wi-Fi use the current connection.
    func downloadNow(_ target: DownloadTarget) {
        wiFiOnly.remove(target)
        consent.apply(.now, to: target.repositoryID)
    }

    // MARK: - Unfinished downloads

    /// Continues the downloads the previous launch did not finish. The
    /// system may have completed some of them meanwhile.
    func resumeUnfinishedDownloads() {
        let saved = defaults.stringArray(forKey: Self.queueKey) ?? []
        for target in saved.compactMap(DownloadTarget.init(storageKey:))
        where cachedState(for: target) != .downloaded {
            // Asked when it was started; Wi-Fi is the safe assumption now.
            append(target, decision: .onWiFi)
        }
        persistsQueue = true
        saveQueue()
    }

    private func saveQueue() {
        guard persistsQueue else { return }
        let targets = [activeDownload].compactMap { $0 } + queue
        defaults.set(targets.map(\.storageKey), forKey: Self.queueKey)
    }

    private func startNextDownload() {
        guard activeDownload == nil, !queue.isEmpty else { return }
        let target = queue.removeFirst()

        let needed = expectedBytes(for: target)
        let alreadyOnDisk = diskUsage[target.repositoryID] ?? 0
        let available = ModelStorage.availableBytes(near: cache.cacheDirectory)
        availableDiskBytes = available
        if let shortfall = ModelStorage.shortfall(
            needed: needed, alreadyOnDisk: alreadyOnDisk, available: available)
        {
            setState(cachedState(for: target), for: target)
            errorMessage = String(
                localized:
                    "Не хватает места для \(target.title): нужно ещё ≈ \(ByteSizeFormatter.file(shortfall)). Удалите ненужные модели в «Хранилище» или освободите место на устройстве."
            )
            startNextDownload()
            return
        }

        activeDownload = target
        if case .variant(let id) = target {
            ModelActivity.libraryDownloadID = id
        }
        setState(.downloading(0), for: target)
        lastProgress[target] = 0

        downloadTask = Task {
            do {
                try await perform(target)
                guard activeDownload == target else { return }
                finishDownload(target)
                let state = cachedState(for: target)
                setState(state, for: target)
                if state != .downloaded {
                    errorMessage = String(
                        localized:
                            "Скачивание завершилось, но не все файлы модели на месте. Попробуйте ещё раз.")
                } else if case .companion(let companion) = target {
                    removeOtherBuilds(of: companion)
                    notifyCompanion(companion, downloaded: true)
                } else if case .draft(let draft) = target {
                    onDraftDownloaded?(draft)
                }
            } catch {
                guard activeDownload == target else { return }
                finishDownload(target)
                setState(cachedState(for: target), for: target)
                if !Task.isCancelled, !(error is CancellationError) {
                    errorMessage = error.localizedDescription
                }
            }
            refreshDiskUsage()
            startNextDownload()
        }
    }

    private func perform(_ target: DownloadTarget) async throws {
        let report: @Sendable (Double) -> Void = { fraction in
            Task { @MainActor in
                self.updateDownload(target, fraction: fraction)
            }
        }
        switch target {
        case .variant(let id):
            guard let model = models.first(where: { $0.id == id }) else { return }
            _ = try await HubDownloader().download(
                id: id, revision: model.revision, matching: Self.downloadPatterns,
                useLatest: false,
                progressHandler: { progress in report(progress.fractionCompleted) })
        case .companion(let companion):
            try await companion.download(progress: report)
        case .draft(let draft):
            try await draft.download(progress: report)
        }
    }

    private func finishDownload(_ target: DownloadTarget) {
        activeDownload = nil
        if case .variant(let id) = target, ModelActivity.libraryDownloadID == id {
            ModelActivity.libraryDownloadID = nil
        }
        downloadTask = nil
        lastProgress[target] = nil
    }

    /// Stops the active download. Files already fetched stay in the cache,
    /// so a later download resumes from them.
    func cancelDownload() {
        guard let target = activeDownload else { return }
        cancel(target)
    }

    /// Cancels an active or queued download.
    func cancel(_ target: DownloadTarget) {
        if let index = queue.firstIndex(of: target) {
            queue.remove(at: index)
            setState(cachedState(for: target), for: target)
            return
        }
        guard activeDownload == target else { return }
        downloadTask?.cancel()
        finishDownload(target)
        setState(cachedState(for: target), for: target)
        refreshDiskUsage()
        startNextDownload()
    }

    func delete(_ model: ModelVariant) throws {
        guard !model.isSystem else { return }
        let target = DownloadTarget.variant(model.id)
        guard activeDownload != target else { return }
        queue.removeAll { $0 == target }
        try removeCache(repositoryID: model.id)
        states[model.id] = .notDownloaded
        diskUsage[model.id] = nil
        ModelUsageLog.forget(model.id)
        refreshDiskUsage()
    }

    /// Unloads the companion, then removes its files.
    func delete(_ companion: CompanionModel) async throws {
        let target = DownloadTarget.companion(companion)
        guard activeDownload != target else { return }
        queue.removeAll { $0 == target }
        await companion.unload()
        try removeFiles(of: target)
        companionStates[companion] = .notDownloaded
        notifyCompanion(companion, downloaded: false)
        refreshDiskUsage()
    }

    /// Frees what an interrupted download of an older build left behind.
    private func removeOtherBuilds(of companion: CompanionModel) {
        let active = companion.repositoryID
        for id in companion.repositoryIDs where id != active {
            do {
                try removeCache(repositoryID: id)
                diskUsage[id] = nil
            } catch {
                AppLog.downloads.error("Older build stays: \(error, privacy: .public)")
            }
        }
    }

    private func removeFiles(of target: DownloadTarget) throws {
        for id in target.repositoryIDs {
            try removeCache(repositoryID: id)
            diskUsage[id] = nil
        }
    }

    /// Removes a drafter's files. `ChatModel.removeDraft` also takes it out
    /// of the live session.
    func delete(_ draft: DraftModel) throws {
        let target = DownloadTarget.draft(draft)
        guard activeDownload != target else { return }
        queue.removeAll { $0 == target }
        try removeCache(repositoryID: draft.repositoryID)
        draftStates[draft] = .notDownloaded
        diskUsage[draft.repositoryID] = nil
        refreshDiskUsage()
    }

    /// Unloads the voice weights and removes their files; the next call
    /// downloads the model again.
    func delete(_ voice: VoiceModel) async throws {
        onVoiceModelUnload?(voice)
        try await Task.detached(priority: .utility) {
            try voice.removeFiles()
        }.value
        voiceStates[voice] = .notDownloaded
        voiceDiskUsage[voice] = nil
        refreshDiskUsage()
    }

    /// Removes files left by interrupted downloads.
    func deletePartialDownloads() throws {
        for target in partialTargets {
            try removeFiles(of: target)
            setState(.notDownloaded, for: target)
        }
        refreshDiskUsage()
    }

    /// Called with a companion and whether it is now on device.
    func observeCompanions(_ observer: @escaping (CompanionModel, Bool) -> Void) {
        companionObservers.append(observer)
    }

    private func notifyCompanion(_ companion: CompanionModel, downloaded: Bool) {
        for observer in companionObservers { observer(companion, downloaded) }
    }

    private func removeCache(repositoryID: String) throws {
        guard let repoID = Repo.ID(rawValue: repositoryID) else { return }
        let manager = FileManager.default
        for directory in [
            cache.repoDirectory(repo: repoID, kind: .model),
            cache.metadataDirectory(repo: repoID, kind: .model),
        ] where manager.fileExists(atPath: directory.path) {
            try manager.removeItem(at: directory)
        }
    }

    func clearError() {
        errorMessage = nil
    }

    private func updateDownload(_ target: DownloadTarget, fraction: Double) {
        guard activeDownload == target else { return }
        let clamped = min(max(fraction, 0), 0.99)
        let previous = lastProgress[target] ?? 0
        guard clamped >= 1 || clamped - previous >= 0.01 else { return }
        lastProgress[target] = clamped
        setState(.downloading(clamped), for: target)
    }

    private func setState(_ state: ModelState, for target: DownloadTarget) {
        switch target {
        case .variant(let id): states[id] = state
        case .companion(let companion): companionStates[companion] = state
        case .draft(let draft): draftStates[draft] = state
        }
    }

    private func cachedState(for target: DownloadTarget) -> ModelState {
        switch target {
        case .variant(let id):
            guard let model = models.first(where: { $0.id == id }) else { return .notDownloaded }
            return Self.cacheStatus(for: model)
        case .companion(let companion):
            return Self.cacheStatus(for: companion)
        case .draft(let draft):
            return Self.cacheStatus(for: draft)
        }
    }

    private func expectedBytes(for target: DownloadTarget) -> Int {
        switch target {
        case .variant(let id): models.first { $0.id == id }?.weightsBytes ?? 0
        case .companion(let companion): companion.approximateBytes
        case .draft(let draft): draft.weightsBytes
        }
    }

    nonisolated private static func cacheStatus(for companion: CompanionModel) -> ModelState {
        if companion.isDownloaded { return .downloaded }
        return companion.repositoryIDs.contains { partialStatus($0) == .partial }
            ? .partial : .notDownloaded
    }

    nonisolated private static func cacheStatus(for draft: DraftModel) -> ModelState {
        draft.isDownloaded ? .downloaded : partialStatus(draft.repositoryID)
    }

    nonisolated private static func partialStatus(_ repositoryID: String) -> ModelState {
        guard let repo = Repo.ID(rawValue: repositoryID) else { return .notDownloaded }
        let directory = HubCache.default.repoDirectory(repo: repo, kind: .model)
        return FileManager.default.fileExists(atPath: directory.path) ? .partial : .notDownloaded
    }

    nonisolated private static func cacheStatus(for voice: VoiceModel) -> ModelState {
        switch voice.state {
        case .downloaded: .downloaded
        case .partial: .partial
        case .notDownloaded: .notDownloaded
        }
    }

    /// Whether the checkpoint is fully in the cache, without a library
    /// instance (the chat checks it before a first-message download).
    nonisolated static func isCached(_ model: ModelVariant) -> Bool {
        cacheStatus(for: model) == .downloaded
    }

    /// Bytes still missing on disk for a checkpoint the chat is about to
    /// download, or nil when it fits.
    nonisolated static func downloadShortfall(for model: ModelVariant) -> Int? {
        guard let repo = Repo.ID(rawValue: model.id) else { return nil }
        let cache = HubCache.default
        let directory = cache.repoDirectory(repo: repo, kind: .model)
        return ModelStorage.shortfall(
            needed: model.weightsBytes,
            alreadyOnDisk: ModelStorage.allocatedBytes(in: directory),
            available: ModelStorage.availableBytes(near: cache.cacheDirectory))
    }

    nonisolated private static func cacheStatus(for model: ModelVariant) -> ModelState {
        if model.isSystem { return SystemModel.isAvailable ? .downloaded : .notDownloaded }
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
    nonisolated private static func hasCompleteWeights(in directory: URL) -> Bool {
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
            for companion in CompanionModel.allCases {
                library.companionStates[companion] = .notDownloaded
            }
            for draft in DraftModel.all {
                library.draftStates[draft] = ids.contains(draft.id) ? .downloaded : .notDownloaded
            }
            for voice in VoiceModel.allCases {
                library.voiceStates[voice] = .notDownloaded
            }
            return library
        }
    }
#endif
