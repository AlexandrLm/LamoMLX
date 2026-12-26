import Foundation
import Synchronization

/// The engine of the app: hands every request to the one that runs the chosen
/// model. Only one of them holds a chat at a time.
nonisolated final class EngineRouter: InferenceEngineProtocol {
    let mlx: any InferenceEngineProtocol
    let system: any InferenceEngineProtocol
    private let usesSystemModel = Mutex(false)

    @MainActor init(
        mlx: any InferenceEngineProtocol = InferenceEngine(),
        system: any InferenceEngineProtocol = SystemModelEngine()
    ) {
        self.mlx = mlx
        self.system = system
    }

    private var current: any InferenceEngineProtocol {
        usesSystemModel.withLock { $0 } ? system : mlx
    }

    // MARK: - Lifecycle

    func load(
        model: ModelVariant, settings: GenerationSettings, history: [ConversationTurn],
        toolsEnabled: Bool, progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        let previous = usesSystemModel.withLock { usesSystemModel in
            defer { usesSystemModel = model.isSystem }
            return usesSystemModel
        }
        if previous != model.isSystem { await (previous ? system : mlx).unload() }
        try await current.load(
            model: model, settings: settings, history: history, toolsEnabled: toolsEnabled,
            progress: progress)
    }

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {
        try await current.apply(settings: settings, history: history)
    }

    func clear() async { await current.clear() }
    func unload() async { await current.unload() }
    func draftState() async -> DraftRuntimeState { await current.draftState() }

    // MARK: - Network

    // Both engines, so that the settings hold for the model chosen next.

    func setToolsEnabled(_ enabled: Bool) async {
        await mlx.setToolsEnabled(enabled)
        await system.setToolsEnabled(enabled)
    }

    func setAutoReadLinksEnabled(_ enabled: Bool) async {
        await mlx.setAutoReadLinksEnabled(enabled)
        await system.setAutoReadLinksEnabled(enabled)
    }

    func setSearchConfiguration(_ configuration: SearchConfiguration) async {
        await mlx.setSearchConfiguration(configuration)
        await system.setSearchConfiguration(configuration)
    }

    // MARK: - Answers

    func stream(prompt: String, images: [Data]) -> AsyncThrowingStream<InferenceEvent, Error> {
        current.stream(prompt: prompt, images: images)
    }

    func stream(
        turn: PromptComposition.Turn, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        current.stream(turn: turn, images: images)
    }

    func stream(
        turn: PromptComposition.Turn, images: [Data], runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        current.stream(turn: turn, images: images, runtime: runtime)
    }

    func stream(grounded request: GroundedRequest) -> AsyncThrowingStream<InferenceEvent, Error> {
        current.stream(grounded: request)
    }

    func stream(voice request: VoiceRequest) -> AsyncThrowingStream<InferenceEvent, Error> {
        current.stream(voice: request)
    }

    func prepareVoice(_ request: VoiceRequest) async { await current.prepareVoice(request) }
    func resetGroundedSession() async { await current.resetGroundedSession() }
    func resetVoiceSession() async { await current.resetVoiceSession() }

    func complete(prompt: String, maxTokens: Int) async throws -> String {
        try await current.complete(prompt: prompt, maxTokens: maxTokens)
    }

    func complete(_ request: UtilityRequest) async throws -> String {
        try await current.complete(request)
    }

    // MARK: - Diagnostics

    func runSmokeTest() async {
        #if DEBUG
            let isSystem = InferenceEngine.smokeVariant()?.isSystem == true
            await (isSystem ? system : mlx).runSmokeTest()
        #endif
    }
}
