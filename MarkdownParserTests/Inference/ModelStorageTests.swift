import Foundation
import Testing

@testable import LamoMLX

struct ModelStorageTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let name = "model-storage-tests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    // MARK: - Disk

    @Test func shortfallKeepsAReserve() {
        let gib = 1 << 30
        // 1 GB to download, 1.4 GB free: the 512 MB reserve does not fit.
        let missing = ModelStorage.shortfall(
            needed: gib, alreadyOnDisk: 0, available: gib + 400 * 1024 * 1024)
        #expect(missing == 112 * 1024 * 1024)
        #expect(ModelStorage.shortfall(needed: gib, alreadyOnDisk: 0, available: 4 * gib) == nil)
        // A partial download only needs the rest.
        #expect(
            ModelStorage.shortfall(
                needed: gib, alreadyOnDisk: gib - 100, available: 600 * 1024 * 1024) == nil)
        // An unknown volume never blocks a download.
        #expect(ModelStorage.shortfall(needed: 100 * gib, alreadyOnDisk: 0, available: nil) == nil)
    }

    @Test func allocatedBytesCountsBlobsOnceAndSkipsLinks() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("storage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let blobs = root.appendingPathComponent("blobs", isDirectory: true)
        let snapshot = root.appendingPathComponent("snapshots/abc", isDirectory: true)
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        let blob = blobs.appendingPathComponent("weights")
        try Data(repeating: 7, count: 200_000).write(to: blob)
        try FileManager.default.createSymbolicLink(
            at: snapshot.appendingPathComponent("model.safetensors"), withDestinationURL: blob)

        let bytes = ModelStorage.allocatedBytes(in: root)
        #expect(bytes >= 200_000)
        #expect(bytes < 400_000)
        #expect(ModelStorage.allocatedBytes(in: root.appendingPathComponent("missing")) == 0)
    }

    @Test func availableBytesWalksUpToAnExistingFolder() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("no-such-\(UUID().uuidString)/deeper/still")
        let free = ModelStorage.availableBytes(near: missing)
        #expect((free ?? 0) > 0)
    }

    // MARK: - Usage log

    @Test func usageLogRemembersAndForgets() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let now = Date()
        #expect(ModelUsageLog.lastUsed("a", defaults: defaults) == nil)
        ModelUsageLog.record("a", at: now.addingTimeInterval(-40 * 86_400), defaults: defaults)
        ModelUsageLog.record("b", at: now, defaults: defaults)
        #expect(ModelUsageLog.isStale("a", now: now, defaults: defaults))
        #expect(!ModelUsageLog.isStale("b", now: now, defaults: defaults))
        // Never loaded is not "stale": there is nothing to judge by.
        #expect(!ModelUsageLog.isStale("c", now: now, defaults: defaults))
        ModelUsageLog.forget("a", defaults: defaults)
        #expect(ModelUsageLog.lastUsed("a", defaults: defaults) == nil)
    }

    // MARK: - Companions

    @Test func companionCatalogIsConsistent() {
        let repositories = Set(CompanionModel.allCases.map(\.repositoryID))
        #expect(repositories.count == CompanionModel.allCases.count)
        for companion in CompanionModel.allCases {
            #expect(companion.approximateBytes > 100_000_000)
            #expect(!companion.title.isEmpty)
            #expect(!companion.explanation.isEmpty)
            #expect(companion.hfURL.absoluteString.contains(companion.repositoryID))
        }
        // No companion shares a repository with a chat checkpoint.
        #expect(repositories.isDisjoint(with: Set(ModelCatalog.variants.map(\.id))))
    }

    @Test func aBuildOnTheDeviceIsUsedInsteadOfANewDownload() {
        let builds = ["new", "old"].map { ModelBuild(repositoryID: $0, revision: "r", bytes: 1) }
        #expect(ModelBuild.active(of: builds) { _ in false }.repositoryID == "new")
        #expect(ModelBuild.active(of: builds) { $0.repositoryID == "old" }.repositoryID == "old")
        #expect(ModelBuild.active(of: builds) { _ in true }.repositoryID == "new")
    }

    /// Deleting a model has to find the files of every build.
    @Test func companionsNameEveryBuild() {
        for companion in CompanionModel.allCases {
            #expect(companion.repositoryIDs.contains(companion.repositoryID))
            #expect(
                ModelLibrary.DownloadTarget.companion(companion).repositoryIDs
                    == companion.repositoryIDs)
        }
        for builds in [TextEmbeddingModel.builds, DocumentOCREngine.builds] {
            #expect(Set(builds.map(\.repositoryID)).count == builds.count)
            #expect(builds.allSatisfy { $0.revision.count == 40 })
            #expect(builds[0].bytes < builds[1].bytes)
        }
        let draft = DraftModel.all[0]
        #expect(ModelLibrary.DownloadTarget.draft(draft).repositoryIDs == [draft.repositoryID])
    }

    /// Vectors of two builds are close but not equal, so a question is never
    /// compared with the vectors of another build.
    @Test func aQuestionIsNotEmbeddedForAnotherBuild() async throws {
        let space = EmbeddingSpace(
            provider: .gemma, modelID: "someone/another-build",
            dimension: NotebookEmbedder.gemmaDimension, recipe: 1)
        #expect(NotebookEmbedder.gemmaSpace.modelID == TextEmbeddingModel.repositoryID)
        #expect(try await NotebookEmbedder().embedQuery("Вопрос", in: space) == nil)
    }

    @Test func downloadTargetsNameTheirRepository() {
        let variant = ModelCatalog.defaultVariant
        #expect(ModelLibrary.DownloadTarget.variant(variant.id).repositoryID == variant.id)
        #expect(ModelLibrary.DownloadTarget.variant(variant.id).title == variant.title)
        #expect(
            ModelLibrary.DownloadTarget.companion(.reranker).repositoryID
                == RerankerService.repositoryID)
    }

    // MARK: - Settings per family

    @Test func settingsWithoutThinkingKeyDecodeAsThinkingOn() throws {
        let legacy = """
            {"temperature":0.1,"topP":1,"topK":50,"repetitionPenalty":1.1,"maxTokens":4096,"contextTokens":8192,"systemPrompt":""}
            """
        let decoded = try JSONDecoder().decode(GenerationSettings.self, from: Data(legacy.utf8))
        #expect(decoded.thinkingEnabled)

        var off = decoded
        off.thinkingEnabled = false
        let roundTrip = try JSONDecoder().decode(
            GenerationSettings.self, from: JSONEncoder().encode(off))
        #expect(!roundTrip.thinkingEnabled)
    }

    @Test func familyStoreKeepsEachFamilyApart() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var lfm = ModelVariant.fourBit.recommendedSettings(physicalMemory: 16 << 30)
        lfm.temperature = 0.3
        var qwen = ModelVariant.qwen35FourB4Bit.recommendedSettings(physicalMemory: 16 << 30)
        qwen.thinkingEnabled = false

        FamilySettingsStore.save(lfm, familyID: ModelFamily.textID, defaults: defaults)
        FamilySettingsStore.save(qwen, familyID: ModelFamily.qwen35FourBID, defaults: defaults)

        #expect(
            FamilySettingsStore.load(familyID: ModelFamily.textID, defaults: defaults)?.temperature
                == 0.3)
        #expect(
            FamilySettingsStore.load(familyID: ModelFamily.qwen35FourBID, defaults: defaults)?
                .thinkingEnabled == false)
        #expect(FamilySettingsStore.load(familyID: "unknown", defaults: defaults) == nil)

        FamilySettingsStore.remove(familyID: ModelFamily.textID, defaults: defaults)
        #expect(FamilySettingsStore.storedFamilyIDs(defaults: defaults) == [ModelFamily.qwen35FourBID])
    }

    @Test @MainActor func switchingFamilyKeepsOnlyThePrompt() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var current = ModelVariant.fourBit.recommendedSettings(physicalMemory: 16 << 30)
        current.systemPrompt = "Мой промпт"
        current.temperature = 1.7

        // A family never configured gets its own recommendation.
        let fresh = ChatModel.familySettings(
            for: .qwen35FourB4Bit, keeping: current, defaults: defaults)
        #expect(fresh.systemPrompt == "Мой промпт")
        #expect(fresh.matchesSampling(ModelVariant.qwen35FourB4Bit.recommendedSampling))

        // A configured one gets its saved values back.
        var saved = fresh
        saved.temperature = 0.4
        saved.systemPrompt = "старый"
        FamilySettingsStore.save(saved, familyID: ModelFamily.qwen35FourBID, defaults: defaults)
        let restored = ChatModel.familySettings(
            for: .qwen35FourB4Bit, keeping: current, defaults: defaults)
        #expect(restored.temperature == 0.4)
        #expect(restored.systemPrompt == "Мой промпт")
    }

    @Test func reasoningSwitchIsAlwaysExplicitWhenOff() {
        // LFM3's template thinks by default: off must be passed explicitly.
        #expect(ModelVariant.fourBit.chatTemplateContext(thinking: true) == nil)
        #expect(
            ModelVariant.fourBit.chatTemplateContext(thinking: false)?["enable_thinking"] as? Bool
                == false)
        #expect(
            ModelVariant.qwen35FourB4Bit.chatTemplateContext(thinking: true)?["enable_thinking"]
                as? Bool == true)
        #expect(
            ModelVariant.qwen35FourB4Bit.chatTemplateContext(thinking: false)?["enable_thinking"]
                as? Bool == false)
    }

    // MARK: - Deletion fallback

    @Test @MainActor func fallbackPrefersTheSameFamily() {
        let removed = ModelVariant.qwen35FourB8Bit
        let downloaded: [ModelVariant] = [.fourBit, .qwen35TwoB4Bit, .qwen35FourB4Bit, removed]
        #expect(ChatModel.fallbackVariant(after: removed, downloaded: downloaded) == .qwen35FourB4Bit)
        #expect(ChatModel.fallbackVariant(after: removed, downloaded: [removed]) == nil)

        let others: [ModelVariant] = [.qwen35TwoB8Bit, .qwen35TwoB4Bit]
        let picked = ChatModel.fallbackVariant(after: .fourBit, downloaded: others)
        #expect(picked == (others.first { $0.isRecommended } ?? .qwen35TwoB4Bit))
    }

    // MARK: - Device fit

    @Test func fitNoteWarnsOnlyWhenTight() {
        let variant = ModelVariant.qwen35FourB8Bit
        #expect(ModelFitNote.make(for: variant, physicalMemory: 64 << 30) == nil)
        let tiny = ModelFitNote.make(for: variant, physicalMemory: 2 << 30)
        #expect(tiny?.isBlocking == true)
    }
}
