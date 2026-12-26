import Foundation
import FoundationModels
import MLXLMCommon
import Testing

@testable import LamoMLX

/// The system model without the model: what the app tells it and what it makes
/// of the answers. The answers themselves are checked by `--smoke-test`.
nonisolated struct SystemModelTests {
    // MARK: - Snapshots

    @Test func snapshotsBecomeTheirNewText() {
        var text = SnapshotText()
        #expect(text.advance(to: "") == [])
        #expect(text.advance(to: "Hel") == [.text("Hel")])
        #expect(text.advance(to: "Hello") == [.text("lo")])
        #expect(text.advance(to: "Hello") == [])
        #expect(text.whole == "Hello")
    }

    @Test func halfOfACharacterWaitsForTheRest() {
        var text = SnapshotText()
        #expect(text.advance(to: "Hi \u{FFFD}") == [.text("Hi ")])
        #expect(text.advance(to: "Hi 👋") == [.text("👋")])
    }

    @Test func anAccentThatArrivesLateIsNotARewrite() {
        var text = SnapshotText()
        _ = text.advance(to: "cafe")
        #expect(text.advance(to: "cafe\u{301}!") == [.text("\u{301}!")])
    }

    @Test func rewrittenTextStartsAgain() {
        var text = SnapshotText()
        _ = text.advance(to: "It is red")
        #expect(text.advance(to: "It was blue") == [.restartText, .text("It was blue")])
        #expect(text.whole == "It was blue")
    }

    @Test func textAfterAToolIsAnotherParagraph() {
        var text = SnapshotText()
        _ = text.advance(to: "Let me look.")
        #expect(text.advance(to: "Sunny", toolCalls: 1) == [.text("Sunny")])
        #expect(text.advance(to: "Sunny.", toolCalls: 1) == [.text(".")])
        #expect(text.whole == "Let me look.\n\nSunny.")
        // The same call does not excuse a second start.
        #expect(
            text.advance(to: "Rain", toolCalls: 1)
                == [.restartText, .text("Let me look.\n\nRain")])
    }

    @Test func lostTrailingSpaceChangesNothing() {
        var text = SnapshotText()
        _ = text.advance(to: "Done.\n")
        #expect(text.advance(to: "Done.") == [])
        #expect(text.whole == "Done.\n")
    }

    // MARK: - Options

    @Test func untouchedSettingsLeaveTheChoiceToTheSystem() {
        let options = SystemModelOptions.chat(ModelVariant.system.recommendedSettings())
        #expect(options.temperature == nil)
        #expect(options.samplingMode == nil)
        #expect(options.maximumResponseTokens == nil)
    }

    @Test func changedSettingsReachTheSystem() {
        var settings = ModelVariant.system.recommendedSettings()
        settings.temperature = 0.5
        settings.topP = 0.75
        settings.maxTokens = 300
        let options = SystemModelOptions.chat(settings)
        #expect(options.temperature == 0.5)
        #expect(options.samplingMode == .random(probabilityThreshold: 0.75))
        #expect(options.maximumResponseTokens == 300)

        settings.temperature = 0
        #expect(SystemModelOptions.chat(settings).samplingMode == .greedy)
        settings.temperature = 1.5
        #expect(SystemModelOptions.chat(settings).temperature == 1)
    }

    // MARK: - Numbers

    @Test func infoSplitsThePromptByTheCache() {
        let info = SystemModelAnswer.info(
            input: 1_000, cached: 800, output: 50, reading: 0.5, writing: 2, isCut: false)
        #expect(info.promptTokens == 200)
        #expect(info.cachedPromptTokens == 800)
        #expect(info.tokensPerSecond == 25)
        #expect(info.stopReason == .stop)

        let cut = SystemModelAnswer.info(
            input: 10, cached: 0, output: 5, reading: -1, writing: 0, isCut: true)
        #expect(cut.stopReason == .length)
        #expect(cut.tokensPerSecond == 0)
        #expect(cut.promptSeconds == 0)
    }

    // MARK: - Transcript

    private static let history = [
        ConversationTurn(role: .user, text: "One"),
        ConversationTurn(role: .assistant, text: "First"),
        ConversationTurn(role: .user, text: "Two"),
        ConversationTurn(role: .assistant, text: "Second"),
        ConversationTurn(role: .user, text: "Three"),
        ConversationTurn(role: .assistant, text: "Third"),
    ]

    private static func kinds(_ entries: [Transcript.Entry]) -> String {
        entries.map {
            switch $0 {
            case .instructions: "I"
            case .prompt: "Q"
            case .response: "A"
            default: "?"
            }
        }.joined()
    }

    @Test func historyBecomesATranscript() {
        let entries = SystemModelSession.entries(
            instructions: "Be brief.", history: Self.history, tools: [])
        #expect(Self.kinds(entries) == "IQAQAQA")
        #expect(
            Self.kinds(
                SystemModelSession.entries(
                    instructions: nil, history: Self.history, tools: [])) == "QAQAQA")
    }

    @Test func shorteningKeepsTheRulesAndStartsWithAQuestion() throws {
        var entries = SystemModelSession.entries(
            instructions: "Be brief.", history: Self.history, tools: [])
        var steps: [String] = []
        while let shorter = SystemModelSession.shortened(entries) {
            entries = shorter
            steps.append(Self.kinds(entries))
        }
        #expect(steps == ["IQA", "I"])
        #expect(SystemModelSession.shortened([]) == nil)
    }

    // MARK: - Tools

    @Test func everyNetworkToolHasASchemaTheSystemTakes() throws {
        for search in SearchConfiguration.Provider.allCases {
            let specs = PromptComposition.toolSchemas(network: true, search: search)
            #expect(!specs.isEmpty)
            let relay = SystemToolRelay()
            let tools = try specs.map { try SystemModelTool($0, relay: relay) }
            #expect(Set(tools.map(\.name)).count == specs.count)
            #expect(tools.allSatisfy { !$0.description.isEmpty })
        }
    }

    @Test func missingArgumentsAreLeftOut() {
        let arguments = SystemModelTool.arguments(
            fromJSON: #"{"query": "weather", "freshness": null}"#)
        #expect(arguments == ["query": .string("weather")])
        #expect(SystemModelTool.arguments(fromJSON: "oops").isEmpty)
    }

    @Test func relayCountsTheCallsOfOneAnswer() async throws {
        let relay = SystemToolRelay()
        let call = ToolCall(function: .init(name: "search", arguments: [String: JSONValue]()))
        relay.begin { _ in "found" }
        #expect(try await relay.call(call) == "found")
        #expect(relay.calls == 1)

        relay.begin(nil)
        #expect(relay.calls == 0)
        // A tool of an earlier turn does not run once the network is off.
        #expect(try await relay.call(call) != "found")
    }

    // MARK: - Errors and state

    @Test func everyStateButReadyHasAReason() {
        #expect(SystemModelError(SystemModel.State.available) == nil)
        for state in [SystemModel.State.turnedOff, .preparing, .unsupportedDevice] {
            #expect(SystemModelError(state)?.errorDescription?.isEmpty == false)
        }
    }

    @Test func cancellationStaysACancellation() {
        #expect(SystemModelError.readable(CancellationError()) is CancellationError)
        #expect(SystemModelError.readable(SystemModelError.tooLong) as? SystemModelError == .tooLong)
    }

    @Test func windowIsOneTheSettingsKnow() {
        #expect(SystemModel.contextTokens(reported: 0) == 4_096)
        #expect(SystemModel.contextTokens(reported: 4_096) == 4_096)
        #expect(SystemModel.contextTokens(reported: 10_000) == 8_192)
    }

    // MARK: - Catalog

    @Test func systemModelStandsApartFromTheDownloads() {
        let system = ModelVariant.system
        #expect(system.isSystem)
        #expect(!ModelCatalog.variants.contains(system))
        #expect(!ModelCatalog.families.contains { $0.isSystem })
        #expect(ModelCatalog.family(for: system) == ModelCatalog.systemFamily)
        #expect(ModelCatalog.variant(withID: system.id) == system)
        #expect(ModelCatalog.variant(withID: ModelVariant.fourBit.id) == .fourBit)
        #expect(ModelCatalog.variant(withID: "nothing") == nil)
        #expect(ModelCatalog.variant(withID: nil) == nil)
        #expect(ModelCatalog.variants.allSatisfy { !$0.isSystem && $0.supportsReasoning })
    }

    @MainActor @Test func systemModelNeedsNothingFromTheDevice() {
        let system = ModelVariant.system
        #expect(system.contextOptions == [system.maxContextTokens])
        #expect(system.fitsInMemory(contextTokens: system.maxContextTokens, physicalMemory: 4 << 30))
        #expect(system.defaultContextTokens(physicalMemory: 4 << 30) == system.maxContextTokens)
        #expect(ModelFitNote.make(for: system, physicalMemory: 4 << 30) == nil)
        #expect(!system.supportsReasoning)
        #expect(!system.supportsKVCompression)
        #expect(DraftModel.compatible(withFamily: system.familyID).isEmpty)
        #expect(!NotebookModelProfile.profile(for: system).allowsFullMode)
        #expect(!NotebookModelProfile.profile(for: system).hasReasoningChannel)
    }

    @Test func settingsFollowTheModelBothWays() {
        let local = ModelVariant.fourBit.recommendedSettings(physicalMemory: 8 << 30)
        let adapted = ModelVariant.system.adaptedSettings(local)
        #expect(adapted.matchesSampling(.systemChoice))
        #expect(adapted.contextTokens == ModelVariant.system.maxContextTokens)
        let back = ModelVariant.fourBit.adaptedSettings(adapted, physicalMemory: 8 << 30)
        #expect(back.matchesSampling(ModelVariant.fourBit.recommendedSampling))
    }
}

@MainActor
struct EngineRouterTests {
    @Test func theChosenModelDecidesWhoAnswers() async throws {
        let mlx = NamedEngine("mlx")
        let system = NamedEngine("system")
        let router = EngineRouter(mlx: mlx, system: system)

        try await load(.fourBit, with: router)
        #expect(try await answer(of: router) == "mlx")
        try await load(.system, with: router)
        #expect(try await answer(of: router) == "system")
        #expect(mlx.log == ["load", "unload"])
        #expect(system.log == ["load"])

        try await load(.fourBit, with: router)
        #expect(system.log == ["load", "unload"])
        #expect(try await router.complete(prompt: "", maxTokens: 1) == "mlx")
    }

    @Test func networkSettingsReachBothEngines() async {
        let mlx = NamedEngine("mlx")
        let system = NamedEngine("system")
        await EngineRouter(mlx: mlx, system: system).setToolsEnabled(false)
        #expect(mlx.log == ["tools false"])
        #expect(system.log == ["tools false"])
    }

    private func load(_ variant: ModelVariant, with router: EngineRouter) async throws {
        try await router.load(
            model: variant, settings: variant.recommendedSettings(), history: [],
            toolsEnabled: true, progress: { _ in })
    }

    private func answer(of router: EngineRouter) async throws -> String {
        var answer = ""
        for try await event in router.stream(prompt: "Who?", images: []) {
            if case .text(let piece) = event { answer += piece }
        }
        return answer
    }
}

@MainActor
struct SystemModelChatTests {
    @Test func loadingAsksForNoDownload() async throws {
        let (model, engine) = try makeModel()
        model.applyVariant(.system)
        await model.load()
        #expect(model.phase == .ready)
        #expect(!model.canResumeDownload)
        #expect(engine.log == ["load"])
        #expect(ChatModel.storedVariant(defaults: model.defaults) == .system)
    }

    @Test func aFailedLoadOffersNoResume() async throws {
        let (model, engine) = try makeModel()
        engine.loadError = SystemModelError.turnedOff
        model.applyVariant(.system)
        await model.load()
        #expect(model.phase == .failed(SystemModelError.turnedOff.localizedDescription))
        #expect(!model.canResumeDownload)
    }

    @Test func codeAgentIsForDownloadedModelsOnly() throws {
        let (model, _) = try makeModel()
        #expect(model.agentRuntimeEnabled)
        model.applyVariant(.system)
        #expect(!model.agentRuntimeEnabled)
        model.applyVariant(.fourBit)
        #expect(model.agentRuntimeEnabled)
    }

    private func makeModel() throws -> (ChatModel, NamedEngine) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXSystem-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let engine = NamedEngine("system")
        let model = ChatModel(
            engine: engine, historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch(), agentRuntimeEnabled: true)
        return (model, engine)
    }
}

/// Answers with its name and writes down what it was asked to do.
@MainActor
private final class NamedEngine: InferenceEngineProtocol {
    private(set) var log: [String] = []
    var loadError: (any Error)?
    private let name: String

    init(_ name: String) { self.name = name }

    func load(
        model: ModelVariant, settings: GenerationSettings, history: [ConversationTurn],
        toolsEnabled: Bool, progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        log.append("load")
        if let loadError { throw loadError }
    }

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}
    func setToolsEnabled(_ enabled: Bool) async { log.append("tools \(enabled)") }

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in
            Task { @MainActor in
                continuation.yield(.text(self.name))
                continuation.finish()
            }
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { name }
    func clear() async {}
    func unload() async { log.append("unload") }
    func runSmokeTest() async {}
}
