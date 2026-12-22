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

        var title: String {
            switch self {
            case .dspark: "DSpark"
            case .dflash2: "DFlash2"
            }
        }

        /// `architectures` entry of the checkpoint's `config.json`.
        var configurationName: String {
            switch self {
            case .dspark: "Lfm2DSparkDraftModel"
            case .dflash2: "DFlash2DraftModel"
            }
        }

        /// Tokens drafted per pass. DSpark can draft 9, but the last three
        /// are rejected too often to pay for their verification: 6 was the
        /// fastest in every prompt set on an M4 Pro. DFlash2 gains from its
        /// full block.
        var draftTokens: Int {
            switch self {
            case .dspark: 6
            case .dflash2: 15
            }
        }

        var summary: String {
            switch self {
            case .dspark:
                String(localized: "Предлагает до 6 токенов за раз. Быстрее в большинстве ответов")
            case .dflash2:
                String(localized: "Предлагает до 15 токенов за раз. Сильнее в предсказуемом тексте")
            }
        }
    }

    let architecture: Architecture
    let bits: Int
    /// Pinned commit, so a re-upload cannot change the weights.
    let revision: String
    let weightsBytes: Int
    let isRecommended: Bool

    var id: String { repositoryID }

    var repositoryID: String {
        "alexLam03/LFM3-1.7B-\(architecture.title)-MLX-\(bits)bit"
    }

    var title: String { "\(architecture.title) · \(bits)-bit" }

    /// Family whose hidden states the drafter was trained on.
    var familyID: String { ModelFamily.textID }

    var hfURL: URL {
        URL(string: "https://huggingface.co/\(repositoryID)") ?? URL(string: "https://huggingface.co")!
    }

    /// KV cache the drafter adds per context token: five full-attention
    /// layers, four KV heads of 128, keys and values in 16 bits.
    static let cacheBytesPerToken = 5 * 2 * 4 * 128 * 2

    /// Weights plus the drafter's cache for a context window.
    func memoryBytes(contextTokens: Int) -> Int {
        weightsBytes + Self.cacheBytesPerToken * max(0, contextTokens)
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

    static let all: [DraftModel] = [
        DraftModel(
            architecture: .dspark, bits: 4,
            revision: "f27b1f1d15d782332cdd41786ab2c1e95b1dfe0c",
            weightsBytes: 184_390_525, isRecommended: false),
        DraftModel(
            architecture: .dspark, bits: 6,
            revision: "782ced845c3dbb00154f68fe3207ddef622b0a3d",
            weightsBytes: 266_310_636, isRecommended: true),
        DraftModel(
            architecture: .dspark, bits: 8,
            revision: "b8ca39e084d506661cfb823995fe88b1f711b57e",
            weightsBytes: 348_230_658, isRecommended: false),
        DraftModel(
            architecture: .dflash2, bits: 4,
            revision: "d3849fccbc47b6919cffc921fa65401eb81461d8",
            weightsBytes: 190_747_817, isRecommended: false),
        DraftModel(
            architecture: .dflash2, bits: 6,
            revision: "b0111a620c18542790acd639685882ad2f465f47",
            weightsBytes: 275_420_448, isRecommended: false),
        DraftModel(
            architecture: .dflash2, bits: 8,
            revision: "663f7ea7e077a55b65c05a2e224f160c1051a392",
            weightsBytes: 360_092_990, isRecommended: false),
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
