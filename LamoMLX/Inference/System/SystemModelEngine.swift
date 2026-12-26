import Foundation
import FoundationModels
import MLXLMCommon
import os

/// Answers with the model built into the system. The model lives in a system
/// process, so there is nothing to load, no GPU work of ours and no
/// `GPUWorkGate`; the system itself queues what its apps ask for.
///
/// The code agent is not offered with it (`ChatModel.agentRuntimeEnabled`):
/// its window is too small for the files, and Apple advises against code.
actor SystemModelEngine: InferenceEngineProtocol {
    typealias Continuation = AsyncThrowingStream<InferenceEvent, Error>.Continuation

    /// Settings of the open chat; nil until `load`.
    private var settings: GenerationSettings?
    private var chat: SystemModelSession?
    /// What the tools of `chat` were made from.
    private var chatTools: ToolSet?
    /// Has read the rules of a call and waits for its first question.
    private var preparedCall: (key: VoiceSessionKey, session: SystemModelSession)?
    /// Titles, summaries and other work nobody watches.
    private var utilities: [UUID: Task<String, any Error>] = [:]

    private var toolsEnabled = true
    private var autoReadLinksEnabled = true
    private var searchConfiguration = SearchConfiguration.defaults

    private struct ToolSet: Equatable {
        let isEnabled: Bool
        let search: SearchConfiguration.Provider

        var specs: [ToolSpec] {
            PromptComposition.toolSchemas(network: isEnabled, search: search)
        }
    }

    // MARK: - Lifecycle

    func load(
        model: ModelVariant, settings: GenerationSettings, history: [ConversationTurn],
        toolsEnabled: Bool, progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        try Self.checkAvailability()
        guard self.settings == nil else { return }
        self.toolsEnabled = toolsEnabled
        open(settings: settings, history: history)
        progress(1)
        // The person is about to write; the system can get ready meanwhile.
        chat?.session.prewarm()
    }

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {
        guard self.settings != nil else { throw InferenceError.notLoaded }
        open(settings: settings, history: history)
    }

    private func open(settings: GenerationSettings, history: [ConversationTurn]) {
        let tools = currentTools
        self.settings = settings
        chatTools = tools
        chat = SystemModelSession(
            instructions: PromptComposition.instructions(settings), history: history,
            tools: tools.specs)
    }

    func clear() async {
        guard let settings else { return }
        open(settings: settings, history: [])
    }

    func unload() async {
        cancelUtilities()
        settings = nil
        chat = nil
        chatTools = nil
        preparedCall = nil
    }

    func setToolsEnabled(_ enabled: Bool) async { toolsEnabled = enabled }
    func setAutoReadLinksEnabled(_ enabled: Bool) async { autoReadLinksEnabled = enabled }
    func setSearchConfiguration(_ configuration: SearchConfiguration) async {
        searchConfiguration = configuration
    }

    private var currentTools: ToolSet {
        ToolSet(isEnabled: toolsEnabled, search: searchConfiguration.active)
    }

    /// Apple Intelligence can be switched off while a chat is open.
    private nonisolated static func checkAvailability() throws {
        if let error = SystemModelError(SystemModel.state) { throw error }
    }

    // MARK: - Chat

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(turn: PromptComposition.Turn(text: prompt), images: images)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        Self.events { try await self.answer(turn, images: images, into: $0) }
    }

    private func answer(
        _ turn: PromptComposition.Turn, images: [Data], into continuation: Continuation
    ) async throws {
        guard let settings, let chat else { throw InferenceError.notLoaded }
        try Self.checkAvailability()
        cancelUtilities()

        let tools = currentTools
        let session =
            tools == chatTools
            ? chat
            : SystemModelSession(
                continuing: chat, instructions: PromptComposition.instructions(settings),
                tools: tools.specs)
        self.chat = session
        chatTools = tools

        let loopGuard = AgentToolLoopGuard()
        var link: PromptComposition.LinkContent?
        if tools.isEnabled, autoReadLinksEnabled, let url = AgentTools.firstURL(in: turn.text) {
            link = await InferenceEngine.linkContent(
                of: url,
                characterLimit: InferenceEngine.autoLinkCharacterLimit(
                    contextTokens: settings.contextTokens),
                loopGuard: loopGuard, continuation: continuation)
            try Task.checkCancellation()
        }

        let answered = try await Self.respond(
            on: session, to: turn.prompt(externalLink: link), images: images,
            options: SystemModelOptions.chat(settings),
            dispatch: tools.isEnabled
                ? InferenceEngine.networkToolDispatch(
                    loopGuard: loopGuard, toolBudget: AgentToolPolicy.makeBudget(),
                    searchConfig: searchConfiguration,
                    search: WebSearchTool.Request(
                        question: turn.text,
                        characterLimit: InferenceEngine.searchCharacterLimit(
                            contextTokens: settings.contextTokens)),
                    networkToolsEnabled: true, continuation: continuation) : nil,
            into: continuation)
        // The chat may have been rebuilt or closed while this was written.
        if self.chat?.session === session.session { self.chat = answered }
    }

    // MARK: - Notebook

    nonisolated func stream(
        grounded request: GroundedRequest
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        Self.events { continuation in
            try await self.beginSeparateTurn()
            _ = try await Self.respond(
                on: SystemModelSession(
                    instructions: request.instructions, history: request.history),
                to: request.prompt, images: request.images,
                options: SystemModelOptions.make(
                    request.sampling, maxTokens: request.maxTokens),
                into: continuation)
        }
    }

    private func beginSeparateTurn() throws {
        guard settings != nil else { throw InferenceError.notLoaded }
        try Self.checkAvailability()
        cancelUtilities()
    }

    // MARK: - Call

    nonisolated func stream(
        voice request: VoiceRequest
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        Self.events { try await self.answer(call: request, into: $0) }
    }

    private func answer(call request: VoiceRequest, into continuation: Continuation) async throws {
        try beginSeparateTurn()
        let session: SystemModelSession
        if let preparedCall, preparedCall.key == request.sessionKey, request.history.isEmpty {
            session = preparedCall.session
        } else {
            session = callSession(request)
        }
        preparedCall = nil
        _ = try await Self.respond(
            on: session, to: request.prompt,
            options: SystemModelOptions.make(request.sampling, maxTokens: request.maxTokens),
            dispatch: request.toolsEnabled
                ? InferenceEngine.networkToolDispatch(
                    loopGuard: AgentToolLoopGuard(), toolBudget: AgentToolPolicy.makeBudget(),
                    searchConfig: searchConfiguration,
                    search: .call(question: request.prompt),
                    networkToolsEnabled: true, continuation: continuation) : nil,
            into: continuation)
    }

    func prepareVoice(_ request: VoiceRequest) async {
        guard settings != nil, SystemModel.isAvailable else { return }
        let session = callSession(request)
        session.session.prewarm()
        preparedCall = (request.sessionKey, session)
    }

    func resetVoiceSession() async { preparedCall = nil }

    private func callSession(_ request: VoiceRequest) -> SystemModelSession {
        SystemModelSession(
            instructions: request.instructions, history: request.history,
            tools: ToolSet(isEnabled: request.toolsEnabled, search: searchConfiguration.active)
                .specs)
    }

    // MARK: - Utility work

    func complete(prompt: String, maxTokens: Int) async throws -> String {
        try await complete(UtilityRequest(prompt: prompt, maxTokens: maxTokens))
    }

    func complete(_ request: UtilityRequest) async throws -> String {
        guard settings != nil else { throw InferenceError.notLoaded }
        try Self.checkAvailability()
        let session = SystemModelSession(
            instructions: request.instructions, history: request.examples)
        let options = SystemModelOptions.exact(maxTokens: request.maxTokens)
        let task = Task {
            try await session.session.respond(to: request.prompt, options: options).content
        }
        let id = UUID()
        utilities[id] = task
        defer { utilities[id] = nil }
        do {
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch {
            throw task.isCancelled ? CancellationError() : SystemModelError.readable(error)
        }
    }

    /// The system answers one request at a time, so background work has to
    /// make way for the person who is waiting.
    private func cancelUtilities() {
        for task in utilities.values { task.cancel() }
    }

    // MARK: - Answering

    private nonisolated static func events(
        _ produce: @escaping @Sendable (Continuation) async throws -> Void
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                #if os(macOS)
                    let activity = BackgroundActivity.begin(reason: "Waiting for an answer")
                    defer { activity.end() }
                #endif
                do {
                    try await produce(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(
                        throwing: Task.isCancelled
                            ? CancellationError() : SystemModelError.readable(error))
                }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    /// Streams one answer and returns the session that holds it. The app
    /// estimates how much fits; when the system counts more, the oldest turns
    /// are left out and the question is asked again.
    private nonisolated static func respond(
        on session: SystemModelSession, to prompt: String, images: [Data] = [],
        options: GenerationOptions, dispatch: SystemToolRelay.Dispatch? = nil,
        into continuation: Continuation
    ) async throws -> SystemModelSession {
        var session = session
        defer { session.relay.begin(nil) }
        while true {
            session.relay.begin(dispatch)
            var answer = SystemModelAnswer(options: options)
            do {
                let snapshots = session.session.streamResponse(
                    to: SystemModelSession.prompt(prompt, images: images), options: options)
                for try await snapshot in snapshots {
                    let events = answer.observe(
                        snapshot.content, usage: snapshot.usage, relay: session.relay)
                    for event in events { continuation.yield(event) }
                }
                try Task.checkCancellation()
                if let info = answer.info(relay: session.relay) { continuation.yield(.info(info)) }
                return session
            } catch LanguageModelError.contextSizeExceeded {
                if !answer.text.isEmpty {
                    // The window ran out in the middle of the answer: the same
                    // to the reader as an answer cut by its own limit.
                    if let info = answer.info(relay: session.relay, isCut: true) {
                        continuation.yield(.info(info))
                    }
                    return session.appending(question: prompt, answer: answer.text.whole)
                }
                guard session.relay.calls == 0, let shorter = session.shortened() else {
                    throw SystemModelError.tooLong
                }
                AppLog.model.notice("System model: window exceeded, leaving out old turns")
                session = shorter
            }
        }
    }
}
