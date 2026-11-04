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

        var isFailure: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    static let variants = ModelCatalog.variants

    static let variantDefaultsKey = "selectedModelVariantID"
    static let toolsEnabledDefaultsKey = "networkToolsEnabled.v1"
    static let autoReadLinksDefaultsKey = "autoReadLinksEnabled.v1"

    static let maxImagesPerMessage = 4

    // MARK: - Model state

    var phase: Phase = .idle {
        didSet {
            // A fresh failure deserves a fresh resume offer, even if the
            // previous one was dismissed with "Позже".
            if phase.isFailure, !oldValue.isFailure {
                resumeOfferDismissed = false
            }
        }
    }
    /// Energy and battery change measured for the most recent answer.
    var lastTurnEnergy: TurnEnergy?
    /// Selected checkpoint. Changing it while a session is loaded rebuilds
    /// that session with the new weights.
    var variant: ModelVariant
    var settings: GenerationSettings
    /// Network tools are on by default. Users can turn them off for privacy or
    /// offline use without unloading the model.
    var networkToolsEnabled: Bool
    /// Automatic reading of the first URL in a user message.
    var autoReadLinksEnabled: Bool
    var searchConfiguration: SearchConfiguration

    // MARK: - Transcript and generation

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

    // MARK: - Internals

    let engine: any InferenceEngineProtocol
    let historyStore: ChatHistoryStore
    /// Long-term memory facade. Injected in tests/previews so a chat never
    /// touches the real database by accident.
    let memory: MemoryController
    // Bookkeeping that no view reads: keeping it out of observation avoids
    // pointless invalidation work on every change.
    @ObservationIgnored var generationTask: Task<Void, Never>?
    /// Identifies the run that owns `isGenerating` and `generationTask`, so a
    /// late-finishing old task cannot reset state that a newer one already set.
    @ObservationIgnored var currentRunID: UUID?
    /// A model swap is between unloading the old session and loading the new
    /// one. Kept synchronous so a second tap cannot start another swap.
    var isSwitchingVariant = false
    /// A saved chat is being opened or a fresh one is being prepared.
    var isLoadingConversation = false
    /// Settings changed but the live session has not been rebuilt yet.
    var settingsNeedApply = false
    /// The live `ChatSession` no longer matches `messages` because a turn was
    /// stopped or failed. The next prompt rebuilds it before generating.
    @ObservationIgnored var sessionDirty = false
    /// Tracked on purpose: `isBusy` reads it.
    var settingsApplyTask: Task<Void, Never>?
    /// Debounced write of the settings draft; typing must not hit UserDefaults
    /// on every character.
    @ObservationIgnored var settingsSaveTask: Task<Void, Never>?
    /// Network toggles are applied in order and awaited before the next answer.
    @ObservationIgnored var networkSettingsTask: Task<Void, Never>?
    /// A saved chat could not be restored into the live session. Shown as an
    /// alert; the previous, consistent conversation stays open.
    var sessionErrorMessage: String?

    /// The user said "Позже" to the current failure; do not ask again on every
    /// return to the foreground until a new failure happens.
    @ObservationIgnored private var resumeOfferDismissed = false

    /// All saved chats, newest first. The open transcript itself lives in
    /// `messages`; a launch always begins with a fresh, unsaved chat.
    var conversations: [StoredConversation] = []
    var currentConversationID: UUID?

    init(
        engine: (any InferenceEngineProtocol)? = nil,
        historyStore: ChatHistoryStore = ChatHistoryStore(),
        memory: MemoryController? = nil
    ) {
        let resolvedEngine = engine ?? InferenceEngine()
        self.engine = resolvedEngine
        self.historyStore = historyStore
        self.memory =
            memory
            ?? MemoryController(
                engine: resolvedEngine,
                historyStore: historyStore)
        variant = Self.storedVariant()
        settings = GenerationSettings.load()
        networkToolsEnabled =
            (UserDefaults.standard.object(forKey: Self.toolsEnabledDefaultsKey) as? Bool)
            ?? true
        autoReadLinksEnabled =
            (UserDefaults.standard.object(forKey: Self.autoReadLinksDefaultsKey) as? Bool)
            ?? true
        searchConfiguration = SearchConfiguration.load()
        conversations = historyStore.load()
    }

    // MARK: - Derived state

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

    /// Only an interrupted download can be resumed; after all files arrived a
    /// failure comes from loading them (memory, corrupt weights), and
    /// "Continue downloading" would be the wrong message.
    var canResumeDownload: Bool {
        hasStartedDownload && !downloadCompleted
    }

    /// The composer may take another image right now.
    var canAttachMoreImages: Bool {
        variant.supportsImages && pendingImages.count < Self.maxImagesPerMessage
    }

    // MARK: - Reasoning disclosures

    func isReasoningExpanded(_ id: UUID) -> Bool {
        expandedReasoningIDs.contains(id)
    }

    func toggleReasoning(_ id: UUID) {
        if expandedReasoningIDs.remove(id) == nil {
            expandedReasoningIDs.insert(id)
        }
    }

    // MARK: - Download resume

    /// A download that failed while the app was in the background can be
    /// resumed from the cache. Offer that when the app becomes active again,
    /// but only for an interrupted download, and only once per failure.
    func handleSceneBecameActive() {
        memory.handleSceneActive()
        guard phase.isFailure, canResumeDownload, !resumeOfferDismissed else { return }
        offersDownloadResume = true
    }

    func dismissDownloadResumeOffer() {
        offersDownloadResume = false
        resumeOfferDismissed = true
    }

    func dismissSessionError() {
        sessionErrorMessage = nil
    }

    // MARK: - Images

    /// Adds a picked image to the composer. Exactly one model in the catalog
    /// accepts images; the caller checks that before offering the attach button.
    func attachImage(_ data: Data) {
        guard canAttachMoreImages, let image = ChatImage.prepare(data) else { return }
        pendingImages.append(image)
    }

    func removePendingImage(_ id: UUID) {
        pendingImages.removeAll { $0.id == id }
    }
}