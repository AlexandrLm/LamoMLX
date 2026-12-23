import Foundation
import Testing

@testable import LamoMLX

struct DraftModelTests {
    @Test func catalogHasBothDraftersInThreePrecisions() {
        let builds = DraftModel.all.map { "\($0.architecture.rawValue)-\($0.bits)" }
        #expect(
            Set(builds) == [
                "dspark-4", "dspark-6", "dspark-8", "dflash2-4", "dflash2-6", "dflash2-8",
            ])
        #expect(builds.count == 6)
        #expect(DraftModel.all.filter(\.isRecommended).count == 1)
        // Weights are pinned to full commit hashes, one per build.
        #expect(Set(DraftModel.all.map(\.revision)).count == 6)
        for draft in DraftModel.all {
            #expect(draft.revision.count == 40)
            #expect(draft.revision.filter(\.isHexDigit).count == 40)
            #expect(DraftModel.withID(draft.id) == draft)
        }
        #expect(DraftModel.withID(nil) == nil)
        #expect(DraftModel.withID("someone/else") == nil)
    }

    @Test func draftersBelongToOneFamilyOnly() {
        for family in ModelCatalog.families {
            let expected = family.id == ModelFamily.textID ? 6 : 0
            #expect(DraftModel.compatible(withFamily: family.id).count == expected)
            for variant in family.variants {
                #expect(DraftModel.compatible(with: variant).count == expected)
            }
        }
    }

    @Test func memoryGrowsWithTheContext() {
        let draft = DraftModel.all[0]
        #expect(draft.memoryBytes(contextTokens: 0) == draft.weightsBytes)
        // 10 KB per token: five layers, four heads of 128, keys and values.
        #expect(draft.memoryBytes(contextTokens: 1_000) - draft.weightsBytes == 10_240_000)
    }

    @Test func aSmallDeviceRunsWithoutTheDrafter() throws {
        let variant = try #require(
            ModelCatalog.variants.first { $0.id == "LiquidAI/LFM3-1.7B-MLX-8bit" })
        let draft = try #require(DraftModel.all.last)
        #expect(!draft.fits(beside: variant, contextTokens: 4_096, physicalMemory: 3 << 30))
        #expect(draft.fits(beside: variant, contextTokens: 4_096, physicalMemory: 24 << 30))
    }

    @Test func selectionSurvivesARelaunchAndDropsUnknownBuilds() {
        let name = "draft-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(DraftSelection.load(defaults: defaults).isEmpty)
        DraftSelection.save([ModelFamily.textID: DraftModel.all[1].id], defaults: defaults)
        #expect(DraftSelection.load(defaults: defaults) == [ModelFamily.textID: DraftModel.all[1].id])
        // A build that left the catalog, or one saved for another family.
        DraftSelection.save(
            [ModelFamily.textID: "gone/model", "other": DraftModel.all[0].id], defaults: defaults)
        #expect(DraftSelection.load(defaults: defaults).isEmpty)
    }

    @Test func generationSettingsDoNotStoreTheDrafter() throws {
        var settings = GenerationSettings.defaults
        settings.draftModelID = DraftModel.all[0].id
        let restored = try JSONDecoder().decode(
            GenerationSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.draftModelID == nil)
        // The engine compares and sanitizes settings with the drafter in them.
        #expect(settings.sanitized().draftModelID == DraftModel.all[0].id)
    }

    #if DEBUG
        @MainActor
        @Test func libraryTracksDraftersNextToModels() {
            let draft = DraftModel.all[1]
            let library = ModelLibrary.preview(downloaded: [draft.id])
            #expect(library.isDownloaded(draft))
            #expect(library.hasCachedData(draft))
            #expect(!library.isDownloaded(DraftModel.all[0]))
            #expect(library.totalDiskBytes >= draft.weightsBytes)
            let target = ModelLibrary.DownloadTarget.draft(draft)
            #expect(target.repositoryID == draft.id)
            #expect(target.title == draft.title)
        }
    #endif

    @Test func tokensPerPass() {
        let statistics = DraftStatistics(
            passes: 4, tokens: 18, draftedTokens: 24, acceptedTokens: 14)
        #expect(statistics.tokensPerPass == 4.5)
        #expect(
            DraftStatistics(passes: 0, tokens: 0, draftedTokens: 0, acceptedTokens: 0)
                .tokensPerPass == 0)
    }
}

@MainActor
struct DraftSelectionChatTests {
    private func makeModel() throws -> (ChatModel, DraftRecordingEngine, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXDraftTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let engine = DraftRecordingEngine()
        let model = ChatModel(engine: engine, historyStore: ChatHistoryStore(directory: url))
        model.variant = try #require(
            ModelCatalog.variants.first { $0.id == "LiquidAI/LFM3-1.7B-MLX-8bit" })
        model.draftSelection = [:]
        model.phase = .ready
        return (model, engine, url)
    }

    @Test func turningADrafterOnRebuildsTheSessionOnce() async throws {
        let saved = UserDefaults.standard.dictionary(forKey: DraftSelection.key)
        defer { UserDefaults.standard.set(saved, forKey: DraftSelection.key) }
        let (model, engine, url) = try makeModel()
        defer { try? FileManager.default.removeItem(at: url) }
        let draft = DraftModel.all[1]

        model.draftDownloaded(draft)
        await model.settingsApplyTask?.value
        #expect(engine.applied == [draft.id])
        #expect(model.draftState == .active(draft.id))
        #expect(model.selectedDraft(familyID: ModelFamily.textID) == draft)
        #expect(!model.settingsNeedApply)

        // A second build does not replace the one in use.
        model.draftDownloaded(DraftModel.all[0])
        await model.settingsApplyTask?.value
        #expect(engine.applied == [draft.id])

        model.selectDraft(nil, familyID: ModelFamily.textID)
        await model.settingsApplyTask?.value
        #expect(engine.applied == [draft.id, nil])
        #expect(model.draftState == .off)
    }

    /// Every rebuild has to keep the drafter: opening a chat from history once
    /// dropped it while the card still said it was on.
    @Test func openingAStoredChatKeepsTheDrafter() async throws {
        let (model, engine, url) = try makeModel()
        defer { try? FileManager.default.removeItem(at: url) }
        let draft = DraftModel.all[1]
        model.draftSelection = [ModelFamily.textID: draft.id]
        for summary in [nil, "Пользователь учит Swift."] {
            var stored = StoredConversation(
                title: "Старый чат",
                messages: [
                    StoredChatMessage(role: "user", text: "Привет", reasoning: ""),
                    StoredChatMessage(role: "assistant", text: "Привет!", reasoning: ""),
                ])
            stored.contextSummary = summary
            model.conversations = [stored]
            await model.openConversation(stored.id)
            #expect(engine.applied.last == draft.id)
            #expect(model.draftState == .active(draft.id))
        }
        #expect(engine.applied.count == 2)
    }

    @Test func anotherFamilyDoesNotGetTheDrafter() throws {
        let (model, _, url) = try makeModel()
        defer { try? FileManager.default.removeItem(at: url) }
        model.draftSelection = [ModelFamily.textID: DraftModel.all[0].id]
        #expect(model.sessionSettings(model.settings).draftModelID == DraftModel.all[0].id)

        model.variant = try #require(
            ModelCatalog.variants.first { $0.familyID != ModelFamily.textID })
        #expect(model.sessionSettings(model.settings).draftModelID == nil)
    }
}

@MainActor
private final class DraftRecordingEngine: InferenceEngineProtocol {
    var applied: [String?] = []

    func load(
        model: ModelVariant, settings: GenerationSettings, history: [ConversationTurn],
        toolsEnabled: Bool, progress: @Sendable @escaping (Double) -> Void
    ) async throws {}

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {
        applied.append(settings.draftModelID)
    }

    func draftState() async -> DraftRuntimeState {
        applied.last.flatMap { $0 }.map { .active($0) } ?? .off
    }

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
