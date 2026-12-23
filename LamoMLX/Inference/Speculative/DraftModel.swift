import Foundation
import HuggingFace

/// A small model that drafts the next tokens so the chat model can check
/// several of them in one pass. It does not change what the chat model
/// would say: every token still comes from the chat model's distribution.
///
/// Free of MLX types: the catalog, the settings and the download queue use
/// it without touching the engine.
nonisolated struct DraftModel: Identifiable, Hashable, Sendable {
    nonisolated enum Architecture: String, CaseIterable, Sendable {
        case dspark
        case dflash2
        /// The multi-token prediction head Qwen trains together with its
        /// model; `mlx-swift-lm` runs it.
        case mtp

        /// Drafters run by `LFM3Drafter`.
        static let lfm3: [Architecture] = [.dspark, .dflash2]

        var title: String {
            switch self {
            case .dspark: "DSpark"
            case .dflash2: "DFlash2"
            case .mtp: "MTP"
            }
        }

        /// `architectures` entry of the checkpoint's `config.json`.
        var configurationName: String {
            switch self {
            case .dspark: "Lfm2DSparkDraftModel"
            case .dflash2: "DFlash2DraftModel"
            case .mtp: "qwen3_5_mtp"
            }
        }

        /// Tokens drafted per pass. DSpark can draft 9, but the last three
        /// are rejected too often to pay for their verification: 6 was the
        /// fastest in every prompt set on an M4 Pro. DFlash2 gains from its
        /// full block. With LFM3-VL shorter blocks were not faster either.
        var draftTokens: Int {
            switch self {
            case .dspark: 6
            case .dflash2: 15
            case .mtp: 1
            }
        }

        /// What the drafter adds per context token, in 16 bits. LFM3: keys and
        /// values of five full-attention layers with four heads of 128, once
        /// in the cache and once in `PromptCheckpoint`. MTP: those of one
        /// layer with four heads of 256, and a hidden state of 2560 in the
        /// checkpoint.
        var cacheBytesPerToken: Int {
            switch self {
            case .dspark, .dflash2: 2 * (5 * 2 * 4 * 128 * 2)
            case .mtp: 1 * 2 * 4 * 256 * 2 + 2560 * 2
            }
        }

        var summary: String {
            switch self {
            case .dspark:
                String(localized: "Предлагает до 6 токенов за раз. Быстрее в большинстве ответов")
            case .dflash2:
                String(localized: "Предлагает до 15 токенов за раз. Сильнее в предсказуемом тексте")
            case .mtp:
                String(localized: "Предлагает по одному токену за раз. В чатах с картинками не работает")
            }
        }
    }

    /// Family whose hidden states the drafter was trained on.
    let familyID: String
    let repositoryID: String
    let architecture: Architecture
    let bits: Int
    /// Pinned commit, so a re-upload cannot change the weights.
    let revision: String
    let weightsBytes: Int
    let isRecommended: Bool
    /// False for builds that can no longer be downloaded. One that is already
    /// on device keeps working and can be deleted.
    var isOffered = true

    var id: String { repositoryID }

    var title: String { "\(architecture.title) · \(bits)-bit" }

    var hfURL: URL {
        URL(string: "https://huggingface.co/\(repositoryID)") ?? URL(string: "https://huggingface.co")!
    }

    /// Weights plus the drafter's cache for a context window.
    func memoryBytes(contextTokens: Int) -> Int {
        weightsBytes + architecture.cacheBytesPerToken * max(0, contextTokens)
    }

    /// Whether the chat model, its cache and this drafter fit the share of
    /// physical memory the app allows itself.
    func fits(beside variant: ModelVariant, contextTokens: Int, physicalMemory: Int) -> Bool {
        GenerationMemoryBudget.fits(
            weightsBytes: variant.weightsBytes + memoryBytes(contextTokens: contextTokens),
            geometry: variant.geometry, contextTokens: contextTokens,
            physicalMemory: physicalMemory)
    }

    // MARK: - Catalog

    static let all = offered + retired

    /// Four bits only: heavier builds gain a few percent of speed at most.
    private static let offered: [DraftModel] = [
        DraftModel(
            familyID: ModelFamily.textID,
            repositoryID: "alexLam03/LFM3-1.7B-DSpark-MLX-4bit",
            architecture: .dspark, bits: 4,
            revision: "f27b1f1d15d782332cdd41786ab2c1e95b1dfe0c",
            weightsBytes: 184_390_525, isRecommended: true),
        DraftModel(
            familyID: ModelFamily.textID,
            repositoryID: "alexLam03/LFM3-1.7B-DFlash2-MLX-4bit",
            architecture: .dflash2, bits: 4,
            revision: "d3849fccbc47b6919cffc921fa65401eb81461d8",
            weightsBytes: 190_747_817, isRecommended: false),
        DraftModel(
            familyID: ModelFamily.visionID,
            repositoryID: "alexLam03/LFM3-VL-2B-DSpark-MLX-4bit",
            architecture: .dspark, bits: 4,
            revision: "f353c04e4179eced1a09f9047e98e0212e4f0f8f",
            weightsBytes: 184_390_706, isRecommended: true),
        DraftModel(
            familyID: ModelFamily.visionID,
            repositoryID: "alexLam03/LFM3-VL-2B-DFlash2-MLX-4bit",
            architecture: .dflash2, bits: 4,
            revision: "788c9fca106b707b5cccc3cff818b65e37397cde",
            weightsBytes: 190_747_992, isRecommended: false),
        DraftModel(
            familyID: ModelFamily.qwen35FourBID,
            repositoryID: "mlx-community/Qwen3.5-4B-MTP-4bit",
            architecture: .mtp, bits: 4,
            revision: "ab6f59bc6627196c611ab8851638651078170485",
            weightsBytes: 67_859_512, isRecommended: true),
    ]

    /// Builds that earlier versions of the app offered.
    private static let retired: [DraftModel] = [
        DraftModel(
            familyID: ModelFamily.textID,
            repositoryID: "alexLam03/LFM3-1.7B-DSpark-MLX-6bit",
            architecture: .dspark, bits: 6,
            revision: "782ced845c3dbb00154f68fe3207ddef622b0a3d",
            weightsBytes: 266_310_636, isRecommended: false, isOffered: false),
        DraftModel(
            familyID: ModelFamily.textID,
            repositoryID: "alexLam03/LFM3-1.7B-DSpark-MLX-8bit",
            architecture: .dspark, bits: 8,
            revision: "b8ca39e084d506661cfb823995fe88b1f711b57e",
            weightsBytes: 348_230_658, isRecommended: false, isOffered: false),
        DraftModel(
            familyID: ModelFamily.textID,
            repositoryID: "alexLam03/LFM3-1.7B-DFlash2-MLX-6bit",
            architecture: .dflash2, bits: 6,
            revision: "b0111a620c18542790acd639685882ad2f465f47",
            weightsBytes: 275_420_448, isRecommended: false, isOffered: false),
        DraftModel(
            familyID: ModelFamily.textID,
            repositoryID: "alexLam03/LFM3-1.7B-DFlash2-MLX-8bit",
            architecture: .dflash2, bits: 8,
            revision: "663f7ea7e077a55b65c05a2e224f160c1051a392",
            weightsBytes: 360_092_990, isRecommended: false, isOffered: false),
    ]

    static func withID(_ id: String?) -> DraftModel? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    /// Drafters that work with a chat checkpoint: any precision of the
    /// family they were trained for.
    static func compatible(with variant: ModelVariant) -> [DraftModel] {
        all.filter { $0.familyID == variant.familyID }
    }

    static func compatible(withFamily familyID: String) -> [DraftModel] {
        all.filter { $0.familyID == familyID }
    }

    // MARK: - Files

    static let requiredFiles = ["config.json", "model.safetensors"]

    /// Snapshot of the pinned commit, or nil until every file is on disk.
    var cachedDirectory: URL? {
        guard let repo = Repo.ID(rawValue: repositoryID),
            let directory = try? HubCache.default.snapshotPath(
                repo: repo, kind: .model, commitHash: revision)
        else { return nil }
        let isComplete = Self.requiredFiles.allSatisfy {
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent($0).path)
        }
        return isComplete ? directory : nil
    }

    var isDownloaded: Bool { cachedDirectory != nil }

    func download(progress: @Sendable @escaping (Double) -> Void) async throws {
        _ = try await HubDownloader().download(
            id: repositoryID, revision: revision, matching: Self.requiredFiles,
            useLatest: false,
            progressHandler: { progress(min(max($0.fractionCompleted, 0), 1)) })
    }
}

/// The drafter the user turned on for each model family.
nonisolated enum DraftSelection {
    static let key = "draftModels.v1"

    /// Family id to drafter id. Drafters that left the catalog are dropped.
    static func load(defaults: UserDefaults = .standard) -> [String: String] {
        let stored = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        return stored.filter { DraftModel.withID($0.value)?.familyID == $0.key }
    }

    static func save(_ selection: [String: String], defaults: UserDefaults = .standard) {
        defaults.set(selection, forKey: key)
    }
}
