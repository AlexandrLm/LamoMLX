import Foundation
import Observation

/// UI layer: owns the transcript, phases and input. All MLX state lives in
/// `InferenceEngine`, so this class can be previewed with a fake engine.
///
/// State is module-internal so behavior can live in focused extensions:
/// settings, lifecycle and generation each have their own file.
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

    static let variants = ModelCatalog.variants

    static let variantDefaultsKey = "selectedModelVariantID"

    var phase: Phase = .idle
    /// Energy and battery change measured for the most recent answer.
    var lastTurnEnergy: TurnEnergy?
    /// Selected checkpoint. Changing it while a session is loaded rebuilds
    /// that session with the new weights.
    var variant: ModelVariant
    var settings: GenerationSettings
    var messages: [ChatMessage] = []
    var isGenerating = false
    /// A stop was requested and the streaming task has not unwound yet. The
    /// input bar keeps showing Stop (disabled) until the task finishes.
    var isStopping = false
    /// True once a download was attempted, so a failure can offer "Continue".
    var hasStartedDownload = false
    /// All weight files arrived; a later failure is a load/OOM error rather
    /// than an interrupted download.
    var downloadCompleted = false
    /// Bumped whenever streamed text is published. The conversation view uses
    /// this as the single auto-scroll trigger for streaming updates.
    var scrollTick = 0
    /// Reasoning disclosures the user opened. Stored outside the row so
    /// LazyVStack recycling cannot collapse them.
    var expandedReasoningIDs: Set<UUID> = []
    /// A download failed and can be resumed after returning to the foreground.
    var offersDownloadResume = false
    /// First prompt typed before the model was loaded. It is sent as soon as
    /// the checkpoint is ready, so the message is not lost behind setup UI.
    var pendingPrompt: String?
    /// Images belonging to `pendingPrompt`, moved out of the composer while the
    /// model loads so the transcript can show them once.
    var pendingPromptImages: [ChatImage] = []
    /// Covers the short gap between tapping Send and `load()` entering its
    /// downloading/loading phase.
    var isPreparingModel = false

    var draft = ""
    /// Images waiting to be sent with the next user message.
    var pendingImages: [ChatImage] = []

    let engine: any InferenceEngineProtocol
    let historyStore: ChatHistoryStore
    var generationTask: Task<Void, Never>?
    /// Identifies the run that owns `isGenerating` and `generationTask`, so a
    /// late-finishing old task cannot reset state that a newer one already set.
    var currentRunID: UUID?
    /// A model swap is between unloading the old session and loading the new
    /// one. Kept synchronous so a second tap cannot start another swap.
    var isSwitchingVariant = false
    /// A saved chat is being opened or a fresh one is being prepared.
    var isLoadingConversation = false
    /// Settings changed but the live session has not been rebuilt yet.
    var settingsNeedApply = false
    /// The live `ChatSession` no longer matches `messages` because a turn was
    /// stopped or failed. The next prompt rebuilds it before generating.
    var sessionDirty = false
    var settingsApplyTask: Task<Void, Never>?
    /// Debounced write of the settings draft; typing must not hit UserDefaults
    /// on every character.
    var settingsSaveTask: Task<Void, Never>?
    /// A saved chat could not be restored into the live session. Shown as an
    /// alert; the previous, consistent conversation stays open.
    var sessionErrorMessage: String?

    /// All saved chats, newest first. The open transcript itself lives in
    /// `messages`; a launch always begins with a fresh, unsaved chat.
    var conversations: [StoredConversation] = []
    var currentConversationID: UUID?

    init(
        engine: (any InferenceEngineProtocol)? = nil,
        historyStore: ChatHistoryStore = ChatHistoryStore()
    ) {
        self.engine = engine ?? InferenceEngine()
        self.historyStore = historyStore
        variant = Self.storedVariant()
        settings = GenerationSettings.load()
        conversations = historyStore.load()
    }

    var isReady: Bool {
        if case .ready = phase { return true }
        return false
    }

    var isBusy: Bool {
        if isSwitchingVariant || isPreparingModel || isLoadingConversation
            || settingsApplyTask != nil
        {
            return true
        }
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

    func dismissSessionError() {
        sessionErrorMessage = nil
    }

    /// Adds a picked image to the composer. Exactly one model in the catalog
    /// accepts images; the caller checks that before offering the attach button.
    func attachImage(_ data: Data) {
        guard variant.supportsImages, pendingImages.count < Self.maxImagesPerMessage,
            let image = ChatImage.prepare(data)
        else { return }
        pendingImages.append(image)
    }

    func removePendingImage(_ id: UUID) {
        pendingImages.removeAll { $0.id == id }
    }

    static let maxImagesPerMessage = 4
}
