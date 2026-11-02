import Foundation
import Observation

#if os(iOS)
    import UIKit
#endif

/// One message in the conversation shown by the UI.
struct ChatMessage: Identifiable, Equatable, Sendable {
    enum Role: Sendable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    var text: String
    /// Private reasoning the model produced before its answer, if any.
    var reasoning: String
    var isStreaming: Bool
    /// The model ran out of its token budget while still reasoning, so the
    /// answer never started. The UI offers a retry instead of an empty bubble.
    var endedWithoutAnswer: Bool
    /// Generation speed reported by the engine at the end of the turn.
    var tokensPerSecond: Double?
    /// Tool calls made while producing this answer.
    var toolActivities: [ToolActivity]

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        reasoning: String = "",
        isStreaming: Bool = false,
        endedWithoutAnswer: Bool = false,
        tokensPerSecond: Double? = nil,
        toolActivities: [ToolActivity] = []
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.isStreaming = isStreaming
        self.endedWithoutAnswer = endedWithoutAnswer
        self.tokensPerSecond = tokensPerSecond
        self.toolActivities = toolActivities
    }
}

/// UI layer: owns the transcript, phases and input. All MLX state lives in
/// `InferenceEngine`, so this class can be previewed with a fake engine.
@MainActor
@Observable
final class ChatModel {
    enum Phase: Equatable {
        case idle
        case downloading(Double)
        case loading
        case ready
        case failed(String)
    }

    static let appTitle = ModelCatalog.appTitle
    static let variants = ModelCatalog.variants
    static let systemPrompt = ModelCatalog.systemPrompt

    private static let variantDefaultsKey = "selectedModelVariantID"

    private(set) var phase: Phase = .idle
    /// Energy and battery change measured for the most recent answer.
    private(set) var lastTurnEnergy: TurnEnergy?
    /// Selected checkpoint. Changing it while a session is loaded rebuilds
    /// that session with the new weights.
    private(set) var variant: ModelVariant
    private(set) var settings: GenerationSettings
    private(set) var messages: [ChatMessage] = []
    private(set) var isGenerating = false
    /// A stop was requested and the streaming task has not unwound yet. The
    /// input bar keeps showing Stop (disabled) until the task finishes.
    private(set) var isStopping = false
    /// True once a download was attempted, so a failure can offer "Continue".
    private(set) var hasStartedDownload = false
    /// Bumped whenever streamed text is published. The conversation view uses
    /// this as the single auto-scroll trigger for streaming updates.
    private(set) var scrollTick = 0
    /// Reasoning disclosures the user opened. Stored outside the row so
    /// LazyVStack recycling cannot collapse them.
    private(set) var expandedReasoningIDs: Set<UUID> = []
    /// A download failed and can be resumed after returning to the foreground.
    private(set) var offersDownloadResume = false

    var draft = ""

    private let engine: any InferenceEngineProtocol
    private let historyStore = ChatHistoryStore()
    private var generationTask: Task<Void, Never>?
    /// Identifies the run that owns `isGenerating` and `generationTask`, so a
    /// late-finishing old task cannot reset state that a newer one already set.
    private var currentRunID: UUID?
    /// A model swap is between unloading the old session and loading the new
    /// one. Kept synchronous so a second tap cannot start another swap.
    private var isSwitchingVariant = false
    /// Settings changed but the live session has not been rebuilt yet.
    private var settingsNeedApply = false
    private var settingsApplyTask: Task<Void, Never>?

    init(engine: (any InferenceEngineProtocol)? = nil) {
        self.engine = engine ?? InferenceEngine()
        variant = Self.storedVariant()
        settings = GenerationSettings.load()
        messages = historyStore.load().map { stored in
            ChatMessage(
                role: stored.role == "user" ? .user : .assistant,
                text: stored.text,
                reasoning: stored.reasoning
            )
        }
    }

    var isReady: Bool {
        if case .ready = phase { return true }
        return false
    }

    var isBusy: Bool {
        if isSwitchingVariant || settingsApplyTask != nil { return true }
        switch phase {
        case .downloading, .loading:
            return true
        default:
            return false
        }
    }

    func isReasoningExpanded(_ id: UUID) -> Bool {
        expandedReasoningIDs.contains(id)
    }

    func toggleReasoning(_ id: UUID) {
        if expandedReasoningIDs.contains(id) {
            expandedReasoningIDs.remove(id)
        } else {
            expandedReasoningIDs.insert(id)
        }
    }

    /// A download that failed while the app was in the background can be
    /// resumed from the cache. Offer that when the app becomes active again.
    func handleSceneBecameActive() {
        guard case .failed = phase, hasStartedDownload else { return }
        offersDownloadResume = true
    }

    func dismissDownloadResumeOffer() {
        offersDownloadResume = false
    }

    /// Persists the values immediately. The live session is rebuilt when
    /// Settings closes, or after the answer currently being written finishes.
    func updateSettings(_ newSettings: GenerationSettings) {
        let sanitized = newSettings.sanitized()
        guard sanitized != settings else { return }
        settings = sanitized
        sanitized.save()
        settingsNeedApply = true
    }

    /// Applies pending generation parameters without reloading model weights.
    func applySettingsIfNeeded() {
        guard settingsNeedApply, isReady, !isGenerating, !isBusy,
            settingsApplyTask == nil
        else { return }

        settingsApplyTask = Task { [weak self] in
            guard let self else { return }

            let attempted = settings
            var succeeded = false

            defer {
                settingsApplyTask = nil
                // A second edit may have landed while the session was rebuilding.
                // Do not retry if the task was cancelled by unloading the model.
                if succeeded, settingsNeedApply, !Task.isCancelled {
                    applySettingsIfNeeded()
                }
            }

            do {
                try await engine.apply(
                    settings: attempted,
                    history: Self.conversationTurns(from: messages)
                )
                succeeded = true
                if settings == attempted {
                    settingsNeedApply = false
                }
            } catch {
                // Keep the flag; the next load or completed answer can retry.
                #if DEBUG
                    print("SETTINGS: failed to apply: \(error)")
                #endif
            }
        }
    }

    /// Applies a new checkpoint. A live session owns one set of weights, so it
    /// is rebuilt with the new model. The transcript is preserved.
    func activateVariant(_ newVariant: ModelVariant) async {
        guard newVariant != variant, !isBusy else { return }

        switch phase {
        case .idle:
            applyVariant(newVariant)
        case .failed:
            applyVariant(newVariant)
            offersDownloadResume = false
            phase = .idle
        case .ready:
            guard !isGenerating else { return }
            isSwitchingVariant = true
            defer { isSwitchingVariant = false }

            await engine.unload()
            applyVariant(newVariant)
            phase = .idle
            await load()
        case .downloading, .loading:
            return
        }
    }

    /// Drops the in-memory checkpoint and returns to the welcome screen. The
    /// transcript stays in memory and on disk, so the next model can continue
    /// the same conversation.
    func releaseModel() async {
        guard isReady, !isGenerating, !isBusy else { return }
        await engine.unload()
        offersDownloadResume = false
        phase = .idle
    }

    private func applyVariant(_ newVariant: ModelVariant) {
        variant = newVariant
        UserDefaults.standard.set(newVariant.id, forKey: Self.variantDefaultsKey)
    }

    private static func storedVariant() -> ModelVariant {
        let id = UserDefaults.standard.string(forKey: variantDefaultsKey)
        return ModelCatalog.variants.first { $0.id == id } ?? ModelCatalog.defaultVariant
    }

    // MARK: - Model lifecycle

    func load() async {
        switch phase {
        case .idle, .failed:
            break
        default:
            return
        }

        offersDownloadResume = false
        settingsNeedApply = false
        phase = .downloading(0)

        #if targetEnvironment(simulator)
            phase = .failed(
                "MLX не работает в симуляторе iOS: ему нужен Metal GPU реального устройства. Запустите приложение на iPhone, iPad или Mac."
            )
        #else
            hasStartedDownload = true

            #if os(iOS)
                // A one-gigabyte download should survive the screen locking.
                UIApplication.shared.isIdleTimerDisabled = true
                defer { UIApplication.shared.isIdleTimerDisabled = false }
            #endif

            do {
                try await engine.load(
                    modelID: variant.id,
                    settings: settings,
                    history: Self.conversationTurns(from: messages),
                    progress: { [weak self] fraction in
                        Task { @MainActor [weak self] in
                            self?.updateDownloadProgress(fraction)
                        }
                    }
                )
                phase = .ready
                applySettingsIfNeeded()
            } catch {
                phase = .failed(error.localizedDescription)
            }
        #endif
    }

    func retry() {
        guard case .failed = phase else { return }
        phase = .idle
        Task { await load() }
    }

    func unload() async {
        stop()
        await generationTask?.value
        settingsApplyTask?.cancel()
        await settingsApplyTask?.value
        settingsApplyTask = nil
        settingsNeedApply = false
        await engine.unload()
        messages.removeAll()
        expandedReasoningIDs.removeAll()
        lastTurnEnergy = nil
        offersDownloadResume = false
        phase = .idle
    }

    /// Rebuilds the session context from visible text only. Recorded reasoning
    /// is not replayed: model templates strip old thoughts anyway.
    private static func conversationTurns(from messages: [ChatMessage]) -> [ConversationTurn] {
        messages.compactMap { message in
            guard !message.text.isEmpty else { return nil }
            return ConversationTurn(
                role: message.role == .user ? .user : .assistant,
                text: message.text
            )
        }
    }

    private func persistConversation() {
        historyStore.save(
            messages.compactMap { message in
                guard !message.isStreaming, !message.text.isEmpty else { return nil }
                return StoredChatMessage(
                    role: message.role == .user ? "user" : "assistant",
                    text: message.text,
                    reasoning: message.reasoning
                )
            }
        )
    }

    private func updateDownloadProgress(_ fraction: Double) {
        switch phase {
        case .downloading:
            phase = fraction >= 1 ? .loading : .downloading(fraction)
        default:
            break
        }
    }

    // MARK: - Chat

    func send() {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, isReady, !isGenerating, !isBusy else { return }

        draft = ""
        messages.append(ChatMessage(role: .user, text: prompt))
        startGeneration(prompt: prompt)
    }

    /// Re-runs the prompt that produced `id` after the model stopped before
    /// writing an answer. The failed assistant bubble is replaced by a fresh one.
    func retry(_ id: UUID) {
        guard isReady, !isGenerating, !isBusy,
            let index = messages.firstIndex(where: { $0.id == id }),
            !messages[index].isStreaming,
            let userIndex = messages[..<index].lastIndex(where: { $0.role == .user })
        else { return }

        let prompt = messages[userIndex].text
        messages.remove(at: index)
        expandedReasoningIDs.remove(id)
        startGeneration(prompt: prompt)
    }

    private func startGeneration(prompt: String) {
        let runID = UUID()
        currentRunID = runID
        isStopping = false
        lastTurnEnergy = nil
        let energyStart = EnergyProbe.snapshot()

        let assistantID = UUID()
        messages.append(
            ChatMessage(id: assistantID, role: .assistant, text: "", isStreaming: true))
        isGenerating = true

        let engine = self.engine

        generationTask = Task { [weak self] in
            guard let self else { return }

            var tokensPerSecond: Double?
            var wasCancelled = false

            // Coalesce streamed chunks so the observable transcript, and every
            // Markdown view reading it, updates at most every 40 ms.
            let clock = ContinuousClock()
            var pendingReasoning = ""
            var pendingText = ""
            var lastFlush = clock.now

            @MainActor func flush() {
                if !pendingReasoning.isEmpty {
                    self.appendReasoning(pendingReasoning, to: assistantID)
                    pendingReasoning = ""
                }
                if !pendingText.isEmpty {
                    self.append(pendingText, to: assistantID)
                    pendingText = ""
                }
            }

            @MainActor func flushIfNeeded() {
                let now = clock.now
                guard lastFlush.duration(to: now) >= .milliseconds(40) else { return }
                flush()
                lastFlush = now
            }

            do {
                for try await event in engine.stream(prompt: prompt) {
                    if Task.isCancelled {
                        wasCancelled = true
                        break
                    }
                    switch event {
                    case .reasoning(let chunk):
                        pendingReasoning += chunk
                        flushIfNeeded()
                    case .text(let chunk):
                        pendingText += chunk
                        flushIfNeeded()
                    case .info(let speed):
                        tokensPerSecond = speed
                    case .tool(let activity):
                        self.updateToolActivity(activity, in: assistantID)
                    }
                }
            } catch is CancellationError {
                // The user pressed stop; the partial answer stays in the transcript.
                wasCancelled = true
            } catch {
                self.append("\n\n⚠️ \(error.localizedDescription)", to: assistantID)
            }

            if Task.isCancelled { wasCancelled = true }

            // Publish whatever is buffered, including a cancelled or failed turn.
            flush()

            self.finishStreaming(
                runID: runID,
                assistantID: assistantID,
                cancelled: wasCancelled,
                tokensPerSecond: tokensPerSecond,
                energyStart: energyStart
            )
        }
    }

    /// Asks the running task to stop. State is reset by the task itself once it
    /// has unwound, so the UI never offers Send while the stream is still alive.
    func stop() {
        guard generationTask != nil else { return }
        isStopping = true
        generationTask?.cancel()
    }

    func clearConversation() async {
        guard !isBusy else { return }
        stop()
        await generationTask?.value
        messages.removeAll()
        expandedReasoningIDs.removeAll()
        lastTurnEnergy = nil
        historyStore.clear()
        await engine.clear()
    }

    private func append(_ chunk: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text += chunk
        scrollTick += 1
    }

    private func appendReasoning(_ chunk: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].reasoning += chunk
        scrollTick += 1
    }

    private func updateToolActivity(_ activity: ToolActivity, in id: UUID) {
        guard let messageIndex = messages.firstIndex(where: { $0.id == id }) else { return }
        if let activityIndex = messages[messageIndex].toolActivities.firstIndex(
            where: { $0.id == activity.id }
        ) {
            messages[messageIndex].toolActivities[activityIndex] = activity
        } else {
            messages[messageIndex].toolActivities.append(activity)
        }
        scrollTick += 1
    }

    private func finishStreaming(
        runID: UUID,
        assistantID: UUID,
        cancelled: Bool,
        tokensPerSecond: Double?,
        energyStart: EnergySnapshot
    ) {
        // A stale task must not touch state owned by a newer generation.
        guard currentRunID == runID else { return }

        lastTurnEnergy = EnergyProbe.turnEnergy(since: energyStart)

        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            messages[index].isStreaming = false
            messages[index].tokensPerSecond = tokensPerSecond
            // A turn that produced no visible text (for example, it was stopped
            // immediately) would otherwise leave an empty bubble behind. A turn
            // that only reasoned or ran tools still has something to show.
            if cancelled {
                for activityIndex in messages[index].toolActivities.indices
                where messages[index].toolActivities[activityIndex].state == .running {
                    messages[index].toolActivities[activityIndex] =
                        messages[index].toolActivities[activityIndex].replacing(state: .failed)
                }
            }

            if messages[index].text.isEmpty, messages[index].reasoning.isEmpty,
                messages[index].toolActivities.isEmpty
            {
                expandedReasoningIDs.remove(assistantID)
                messages.remove(at: index)
            } else if !cancelled, messages[index].text.isEmpty {
                // The stream ended on its own while still thinking: either the
                // max-token budget ran out or the model stopped without answering.
                messages[index].endedWithoutAnswer = true
            }
        }
        persistConversation()

        isGenerating = false
        isStopping = false
        generationTask = nil
        currentRunID = nil
        applySettingsIfNeeded()
    }

    // MARK: - Debug smoke test

    #if DEBUG
        /// Run the app with `--smoke-test` to verify the model end to end from the CLI.
        func runSmokeTest() async {
            await engine.runSmokeTest()
        }

        /// A ready conversation backed by `PreviewInferenceEngine`.
        static func preview() -> ChatModel {
            let model = ChatModel(engine: PreviewInferenceEngine())
            model.phase = .ready
            return model
        }

        static func previewWithConversation() -> ChatModel {
            let model = preview()
            model.messages = [
                ChatMessage(role: .user, text: "Привет! Что ты умеешь?"),
                ChatMessage(
                    role: .assistant,
                    text: "Я работаю прямо на устройстве: могу ответить на вопрос, объяснить код или помочь с текстом.",
                    reasoning:
                        "Пользователь здоровается и спрашивает о возможностях. Отвечу кратко и предложу примеры.",
                    tokensPerSecond: 42
                ),
            ]
            return model
        }
    #endif
}
