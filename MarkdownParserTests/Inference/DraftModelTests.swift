import Foundation
import Testing

@testable import LamoMLX

struct DraftModelTests {
    @Test func onlyFourBitBuildsAreOffered() {
        let offered = DraftModel.all.filter(\.isOffered)
        #expect(offered.allSatisfy { $0.bits == 4 })
        for family in ModelCatalog.families {
            let builds = offered.filter { $0.familyID == family.id }
            let expected: [DraftModel.Architecture] =
                switch family.id {
                case ModelFamily.textID, ModelFamily.visionID: [.dspark, .dflash2]
                case ModelFamily.qwen35FourBID: [.mtp]
                default: []
                }
            #expect(builds.map(\.architecture) == expected)
            #expect(builds.filter(\.isRecommended).count == (expected.isEmpty ? 0 : 1))
            for variant in family.variants {
                #expect(DraftModel.compatible(with: variant).filter(\.isOffered) == builds)
            }
        }
    }

    @Test func olderBuildsStillWorkButAreNotRecommended() {
        let retired = DraftModel.all.filter { !$0.isOffered }
        #expect(retired.count == 4)
        for draft in retired {
            #expect(!draft.isRecommended)
            #expect(DraftModel.withID(draft.id) == draft)
        }
    }

    @Test func weightsArePinned() {
        #expect(Set(DraftModel.all.map(\.id)).count == DraftModel.all.count)
        // Full commit hashes, one per build.
        #expect(Set(DraftModel.all.map(\.revision)).count == DraftModel.all.count)
        for draft in DraftModel.all {
            #expect(draft.revision.count == 40)
            #expect(draft.revision.filter(\.isHexDigit).count == 40)
            #expect(DraftModel.withID(draft.id) == draft)
        }
        #expect(DraftModel.withID(nil) == nil)
        #expect(DraftModel.withID("someone/else") == nil)
    }

    @Test func memoryGrowsWithTheContext() {
        let draft = DraftModel.all[0]
        #expect(draft.memoryBytes(contextTokens: 0) == draft.weightsBytes)
        // 10 KB per token: five layers, four heads of 128, keys and values.
        // The checkpoint of the prompt holds them a second time.
        #expect(draft.memoryBytes(contextTokens: 1_000) - draft.weightsBytes == 20_480_000)
    }

    @Test func aSmallDeviceRunsWithoutTheDrafter() throws {
        let variant = try #require(
            ModelCatalog.variants.first { $0.id == "LiquidAI/LFM3-1.7B-MLX-8bit" })
        let draft = try #require(DraftModel.compatible(with: variant).last)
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

/// One at a time: some of them save the choice to the app's own defaults and
/// put the old value back.
@MainActor
@Suite(.serialized)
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

    /// The 6- and 8-bit builds of earlier versions keep working until a build
    /// the app still offers is downloaded.
    @Test func anOfferedBuildReplacesARetiredOne() async throws {
        let saved = UserDefaults.standard.dictionary(forKey: DraftSelection.key)
        defer { UserDefaults.standard.set(saved, forKey: DraftSelection.key) }
        let (model, engine, url) = try makeModel()
        defer { try? FileManager.default.removeItem(at: url) }
        let old = try #require(
            DraftModel.compatible(withFamily: ModelFamily.textID).first { !$0.isOffered })
        let new = try #require(
            DraftModel.compatible(withFamily: ModelFamily.textID).first { $0.isRecommended })
        model.draftSelection = [ModelFamily.textID: old.id]
        #expect(model.sessionSettings(model.settings).draftModelID == old.id)

        model.draftDownloaded(new)
        await model.settingsApplyTask?.value
        #expect(engine.applied == [new.id])
        #expect(model.selectedDraft(familyID: ModelFamily.textID) == new)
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
