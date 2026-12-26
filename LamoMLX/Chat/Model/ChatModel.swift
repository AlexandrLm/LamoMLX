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
    /// Files where the person's own version won over the agent's.
    enum AgentRunNotice: Equatable, Sendable {
        /// Edited while the agent was working; its version was not applied.
        case conflicts([String])
        /// Edited after the agent; undo left them alone.
        case editsKept([String])
        /// The model gave its sample back with little or nothing changed.
        case sampleLeft
    }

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

    static let maxImagesPerMessage = ChatAttachmentSupport.maxVisionImages
    static let maxAttachmentsPerMessage = ChatAttachmentSupport.maxAttachments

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
    /// Measures the answer being written. Not observed: the metrics screen
    /// reads it on its own clock, and the chat has no use for it.
    @ObservationIgnored var answerMeter: AnswerMeter?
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
    /// Drafter turned on for each model family, by id. Kept apart from
    /// `settings`: resetting the parameters must not turn it off.
    var draftSelection: [String: String]
    /// Whether the loaded session answers with the drafter.
    var draftState = DraftRuntimeState.off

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
    /// Reasoning disclosures the user opened. Stored outside the row so
    /// LazyVStack recycling cannot collapse them.
    var expandedReasoningIDs: Set<UUID> = []
    /// A download failed and can be resumed after returning to the foreground.
    var offersDownloadResume = false
    /// First prompt typed before the model was loaded. It is sent as soon as
    /// the checkpoint is ready, so the message is not lost behind setup UI.
    var pendingPrompt: String?
    /// Attachments belonging to `pendingPrompt`, moved out of the composer
    /// while the model loads so the transcript can show them once.
    var pendingPromptAttachments: [ChatAttachment] = []
    /// Covers the short gap between tapping Send and `load()` entering its
    /// downloading/loading phase.
    var isPreparingModel = false

    /// Text in the composer. Kept per chat; see `ChatModel+Drafts`.
    var draft = "" {
        didSet { if draft != oldValue { draftChanged() } }
    }
    /// Files waiting to be sent with the next user message.
    var pendingAttachments: [ChatAttachment] = [] {
        didSet { if pendingAttachments != oldValue { draftChanged() } }
    }
    /// A rejected attachment or a file that could not be read. The composer
    /// shows it inline and clears it automatically.
    var attachmentNotice: String?
    /// A picked file is being read or a PDF is being rendered.
    var isProcessingAttachments = false

    // MARK: - Internals

    let engine: any InferenceEngineProtocol
    let historyStore: ChatHistoryStore
    /// Writes snapshots without blocking the main actor.
    @ObservationIgnored let historyWriter: ChatHistoryWriter
    /// Composer content of the chats that are not open, by draft key.
    @ObservationIgnored var drafts: [String: ChatDraft] = [:]
    /// Debounced hand-off of the open draft to the history writer.
    @ObservationIgnored var draftSaveTask: Task<Void, Never>?
    /// Serializes snapshot hand-off so `flushHistory()` sees the latest one.
    @ObservationIgnored var historyEnqueueTask: Task<Void, Never>?
    // Bookkeeping that no view reads: keeping it out of observation avoids
    // pointless invalidation work on every change.
    @ObservationIgnored var generationTask: Task<Void, Never>?
    /// In-flight checkpoint download/load task so the user can cancel a large
    /// download from `ModelDownloadView`.
    @ObservationIgnored var loadTask: Task<Void, Never>?
    /// Identifies the load that owns `phase`. A cancelled load unwinds later
    /// and must not touch the phase of the one that replaced it.
    @ObservationIgnored var currentLoadID: UUID?
    /// The engine's part of the current load, so any caller can be cancelled.
    @ObservationIgnored var engineLoadTask: Task<Void, any Error>?
    /// A cancelled load giving its weights back; the next load waits for it.
    @ObservationIgnored var loadCleanupTask: Task<Void, Never>?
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
    /// Auto-dismiss timer for `attachmentNotice`.
    @ObservationIgnored var attachmentNoticeTask: Task<Void, Never>?
    /// A saved chat could not be restored into the live session. Shown as an
    /// alert; the previous, consistent conversation stays open.
    var sessionErrorMessage: String?
    /// Chats could not be read from or written to disk. Shown as an alert.
    var historyErrorMessage: String?

    /// The user said "Позже" to the current failure; do not ask again on every
    /// return to the foreground until a new failure happens.
    @ObservationIgnored private var resumeOfferDismissed = false

    /// All saved chats, newest first. The open transcript itself lives in
    /// `messages`; a launch always begins with a fresh, unsaved chat.
    var conversations: [StoredConversation] = []
    /// Lowercased title and message text per chat. Rebuilt after changes so
    /// the sidebar search does not scan the archive on every body update.
    @ObservationIgnored var conversationSearchIndex: [UUID: String] = [:]
    var currentConversationID: UUID?
    /// Virtual mini-app folder for the open chat. It survives turns and is
    /// saved with the conversation, while individual files can be replaced
    /// without touching the rest of the project.
    var miniAppProject: MiniAppProject?
    /// The app this chat was opened to change, until the chat is saved.
    @ObservationIgnored var editedMiniAppID: MiniApp.ID?
    /// The project of a saved chat changed: its app on the shelf follows.
    @ObservationIgnored var onMiniAppSaved:
        ((_ project: MiniAppProject?, _ chat: UUID, _ app: MiniApp.ID?) -> Void)?
    /// Sticky per-chat mode. The mini-app bar switches it once a project
    /// exists; the first successful project turn also moves the chat to `.code`.
    var agentMode: AgentMode = .chat
    var agentRunNotice: AgentRunNotice?
    /// Line-level summary of the last completed code turn, for the workspace.
    var agentLastChanges: [AgentFileChange] = []
    /// First project parsed from the streaming answer text, so the mini-app
    /// bar can appear before the turn commits. It is never persisted or
    /// committed directly; `miniAppProject` wins.
    var agentLiveProject: MiniAppProject?
    /// The last applied agent turn. Undo is a single step.
    var agentUndo: AgentProjectUndo?
    /// Edits of a turn that was stopped, failed or left the app broken. The
    /// next code turn goes on from them unless they are discarded.
    var agentPending: AgentPendingEdits?

    // MARK: - Context window

    /// Summary of the turns the model no longer reads verbatim. It goes into
    /// the system message and is saved with the chat.
    var contextSummary: String?
    /// First message the model reads verbatim. Earlier messages stay on
    /// screen but reach the model only through `contextSummary`. Always nil
    /// or the id of a user message in `messages`.
    var contextStartID: UUID?
    /// The chat is summarizing its early part before the next answer.
    var isCompactingContext = false
    /// Tokens the live session held after the last answer, as the engine
    /// reported them. Nil until a turn finishes in this session.
    var contextTokensUsed: Int?
    /// Real tokens per estimated token, learned from finished turns.
    @ObservationIgnored var contextCalibration: Double = 1

    // MARK: - Editing

    /// User message whose text is back in the composer. Sending replaces it
    /// and everything after it.
    var editingMessageID: UUID?
    /// Draft and attachments the user had before starting an edit, restored
    /// when the edit is cancelled.
    @ObservationIgnored var draftBeforeEditing: (text: String, attachments: [ChatAttachment])?
    /// Background title for a new chat; an interactive turn preempts it.
    @ObservationIgnored var titleTask: Task<Void, Never>?
    /// Whether the chat offers the code agent. Files do not fit the small
    /// window of the system model, and Apple advises against code with it.
    var agentRuntimeEnabled: Bool { allowsAgentRuntime && !variant.isSystem }
    /// Feature flag; enabled by default in stage 4. Injected in tests.
    @ObservationIgnored private let allowsAgentRuntime: Bool
    /// Where the chat keeps its settings. Injected in tests, which run inside
    /// the app and must not touch the settings of its user.
    @ObservationIgnored let defaults: UserDefaults
    /// Where the key of the search service is kept.
    @ObservationIgnored let secrets: SecretStore

    init(
        engine: (any InferenceEngineProtocol)? = nil,
        historyStore: ChatHistoryStore = ChatHistoryStore(),
        defaults: UserDefaults = .standard,
        agentRuntimeEnabled: Bool = AgentRuntimeSettings.isEnabled
    ) {
        let resolvedEngine = engine ?? EngineRouter()
        self.engine = resolvedEngine
        self.historyStore = historyStore
        self.defaults = defaults
        let secrets = SecretStore.matching(defaults)
        self.secrets = secrets
        self.historyWriter = ChatHistoryWriter(store: historyStore)
        allowsAgentRuntime = agentRuntimeEnabled
        let storedVariant = Self.storedVariant(defaults: defaults)
        variant = storedVariant
        settings = storedVariant.adaptedSettings(GenerationSettings.load(defaults: defaults))
        networkToolsEnabled =
            (defaults.object(forKey: Self.toolsEnabledDefaultsKey) as? Bool)
            ?? true
        autoReadLinksEnabled =
            (defaults.object(forKey: Self.autoReadLinksDefaultsKey) as? Bool)
            ?? true
        searchConfiguration = SearchConfiguration.load(defaults: defaults, secrets: secrets)
        draftSelection = DraftSelection.load(defaults: defaults)
        conversations = historyStore.load()
        historyErrorMessage = historyStore.storageError
        historyStore.removeLegacyMemoryArchive()
        rebuildConversationSearchIndex()
        restoreDraftsAtLaunch()
        observeHistoryFailures()
    }

    // MARK: - Derived state

    var isReady: Bool {
        if case .ready = phase { return true }
        return false
    }

    /// The committed project wins. The live staging project only bridges the
    /// gap before the first successful code turn is committed.
    var visibleMiniAppProject: MiniAppProject? {
        miniAppProject ?? agentLiveProject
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

    /// The composer has something to send and is not busy or generating.
    var canSend: Bool {
        !isGenerating && !isBusy && !isProcessingAttachments
            && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !pendingAttachments.isEmpty)
    }

    /// The composer may take another file right now.
    var canAttachMoreAttachments: Bool {
        pendingAttachments.count < Self.maxAttachmentsPerMessage
    }

    /// The composer may take another photo or PDF page right now.
    var canAttachMoreImages: Bool {
        variant.supportsImages && visionImageCount < Self.maxImagesPerMessage
    }

    var visionImageCount: Int {
        pendingAttachments.reduce(0) { $0 + $1.images.count }
    }

    /// Text budget for one message: enough for a real source file, still
    /// proportional to the configured context. A 8192-token context gets about
    /// 12K characters, which leaves room for the answer and history.
    static func attachmentTextLimit(for contextTokens: Int) -> Int {
        min(48_000, max(4_000, contextTokens * 3 / 2))
    }

    var remainingAttachmentTextCharacters: Int {
        let used = pendingAttachments.reduce(0) { $0 + ($1.text?.count ?? 0) }
        return max(
            0,
            Self.attachmentTextLimit(for: settings.contextTokens) - used)
    }

    var remainingVisionImageSlots: Int {
        max(0, Self.maxImagesPerMessage - visionImageCount)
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

    // MARK: - Attachments

    /// Adds a photo from the system picker. Vision variants keep the pixels;
    /// text variants run the system OCR and attach the recognized text.
    func attachImage(_ data: Data) {
        guard !isProcessingAttachments else { return }
        guard canAttachMoreAttachments else {
            showAttachmentNotice(Self.attachmentCountMessage)
            return
        }

        if variant.supportsImages {
            guard canAttachMoreImages else {
                showAttachmentNotice(Self.visionImageCountMessage)
                return
            }
            guard let image = ChatImage.prepare(data) else {
                showAttachmentNotice(
                    ChatAttachmentError.unreadable(
                        String(localized: "Изображение")
                    ).localizedDescription)
                return
            }
            pendingAttachments.append(.image(image))
            clearAttachmentNotice()
            return
        }

        let conversationID = currentConversationID
        let textLimit = remainingAttachmentTextCharacters
        isProcessingAttachments = true
        Task {
            defer { isProcessingAttachments = false }
            do {
                let attachment = try await ChatAttachmentProcessor.prepareImage(
                    data: data,
                    name: String(localized: "Изображение"),
                    allowsVision: false,
                    textCharacterLimit: textLimit,
                    imageSlots: 0)
                guard currentConversationID == conversationID else { return }
                guard canAttachMoreAttachments else {
                    showAttachmentNotice(Self.attachmentCountMessage)
                    return
                }
                pendingAttachments.append(attachment)
                clearAttachmentNotice()
            } catch {
                showAttachmentNotice(error.localizedDescription)
            }
        }
    }

    /// Reads picked files off the main actor. PDFs can take a moment to render
    /// and scanned pages are OCR'd, so the composer shows a progress state
    /// while this runs.
    func attachFiles(_ urls: [URL]) {
        guard !urls.isEmpty, !isProcessingAttachments else { return }
        isProcessingAttachments = true
        let conversationID = currentConversationID
        let allowsVision = variant.supportsImages

        Task {
            defer { isProcessingAttachments = false }

            for url in urls {
                // A chat switch or a model swap while the picker was open
                // makes the file belong to a different composer.
                guard currentConversationID == conversationID else { return }
                guard canAttachMoreAttachments else {
                    showAttachmentNotice(Self.attachmentCountMessage)
                    break
                }
                do {
                    let attachment = try await ChatAttachmentProcessor.prepare(
                        url: url,
                        allowsVision: allowsVision,
                        textCharacterLimit: remainingAttachmentTextCharacters,
                        imageSlots: remainingVisionImageSlots)
                    guard currentConversationID == conversationID else { return }
                    pendingAttachments.append(attachment)
                    clearAttachmentNotice()
                } catch {
                    showAttachmentNotice(error.localizedDescription)
                }
            }
        }
    }

    func removePendingAttachment(_ id: UUID) {
        pendingAttachments.removeAll { $0.id == id }
    }

    func dismissAttachmentNotice() {
        attachmentNoticeTask?.cancel()
        attachmentNoticeTask = nil
        attachmentNotice = nil
    }

    /// The system picker itself failed (permissions, unreadable file).
    func reportAttachmentImportError(_ message: String) {
        showAttachmentNotice(message)
    }

    static let attachmentCountMessage = String(
        localized: "К сообщению можно приложить не больше 4 файлов.")
    static let visionImageCountMessage = String(
        localized: "К сообщению можно приложить не больше 4 изображений и страниц PDF."
    )

    private func showAttachmentNotice(_ message: String) {
        guard !message.isEmpty else { return }
        attachmentNotice = message
        attachmentNoticeTask?.cancel()
        attachmentNoticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.attachmentNotice = nil
            self?.attachmentNoticeTask = nil
        }
    }

    private func clearAttachmentNotice() {
        guard attachmentNotice != nil else { return }
        dismissAttachmentNotice()
    }
}