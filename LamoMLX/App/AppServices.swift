import AppIntents
import Foundation
import MLX
import Observation
import os

#if os(iOS)
    import UIKit
#endif

/// Something outside the window asks the interface to do: a menu command, a
/// shortcut, a shared file.
enum AppRequest: Equatable {
    /// Opens a fresh chat; a prompt is sent at once.
    case newChat(prompt: String?)
    case newNotebook
    case openNotebook(UUID)
    case openMiniApp(UUID)
    /// Opens the chat this app is changed in.
    case editMiniApp(UUID)
    /// A new chat in code mode.
    case newMiniApp
    case openSettings
    case openVoice
    /// Files, links and text put into the inbox by the share extension.
    case importShared
}

/// Everything that exists once per process. Windows show it and never own it:
/// two chat models would overwrite each other's history and hold two copies
/// of the weights.
@MainActor
@Observable
final class AppServices {
    static let shared: AppServices = {
        let usesOwnData = LaunchMode.current.usesOwnData
        // Before anything asks where the models are.
        ModelCacheLocation.prepare(migrates: usesOwnData)
        return usesOwnData ? AppServices() : AppServices.isolated()
    }()

    let model: ChatModel
    let library: ModelLibrary
    let notebooks: NotebookController
    let voice: VoiceCallController
    let miniApps: MiniAppLibrary
    /// Set from anywhere, handled and cleared by the window.
    var request: AppRequest?

    @ObservationIgnored private var memoryPressure: (any DispatchSourceMemoryPressure)?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    /// Services over an empty temporary folder: tests and command-line
    /// diagnostics run inside the real app and must not touch the chats,
    /// notebooks and settings of its user.
    static func isolated() -> AppServices {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLX-\(UUID().uuidString)", isDirectory: true)
        let defaults = UserDefaults(suiteName: directory.lastPathComponent) ?? .standard
        return AppServices(
            model: ChatModel(
                historyStore: ChatHistoryStore(directory: directory), defaults: defaults),
            notebookDatabase: try? NotebookDatabase(
                directory: directory.appendingPathComponent("Notebooks", isDirectory: true)))
    }

    init(
        model: ChatModel? = nil, library: ModelLibrary? = nil,
        notebookDatabase: NotebookDatabase? = nil, miniApps: MiniAppLibrary? = nil
    ) {
        let isOwn = model == nil
        let model = model ?? ChatModel()
        let library = library ?? ModelLibrary()
        let voice = VoiceCallController(chat: model)
        library.onVoiceModelUnload = { [weak voice] voiceModel in
            voice?.unloadVoiceModel(voiceModel)
        }
        library.onDraftDownloaded = { [weak model] draft in
            model?.draftDownloaded(draft)
        }
        self.model = model
        self.library = library
        self.voice = voice
        let notebooks = NotebookController(
            chat: model, library: library, database: notebookDatabase)
        notebooks.audio.isCallActive = { [weak voice] in voice?.isActive ?? false }
        voice.onStart = { [weak notebooks] in notebooks?.audio.callStarted() }
        self.notebooks = notebooks

        // A model from outside means a preview or a test: the shelf of the
        // person must not fill with its samples.
        let miniApps = miniApps ?? (isOwn ? MiniAppLibrary() : .temporary())
        miniApps.importOnce(from: model.conversations)
        model.onMiniAppSaved = { [weak miniApps] project, chat, app in
            miniApps?.update(project, chat: chat, app: app)
        }
        self.miniApps = miniApps
    }

    // MARK: - Mini apps

    /// The chat of the app, or a new one with its files when that is gone.
    func openChat(changing app: MiniApp) async {
        if let chat = app.chatID, model.conversations.contains(where: { $0.id == chat }) {
            await model.openConversation(chat)
            model.setAgentMode(.code)
        } else {
            await model.startNewChat(changing: app)
        }
    }

    func actions(for app: MiniApp) -> MiniAppScreen.Actions {
        MiniAppScreen.Actions(
            edit: { [weak self] in self?.request = .editMiniApp(app.id) },
            fix: { [weak self] error in
                guard let self, !model.isBusy, !model.isGenerating else { return }
                notebooks.close()
                Task {
                    await self.openChat(changing: app)
                    self.model.askToFix(error)
                }
            })
    }

    /// Starts reacting to the system. Called once by the app, not by previews.
    func start() {
        guard memoryPressure == nil else { return }
        observeMemoryPressure()
        observeLifecycle()
        if LaunchMode.current.usesOwnData {
            library.resumeUnfinishedDownloads()
            observeNotebookNames()
            observeShortcutNames()
            CrashReportStore.shared.start()
        }
    }

    // MARK: - Share sheet

    /// Keeps the share sheet's list of notebooks up to date and takes in what
    /// it left while the app was closed.
    private func observeNotebookNames() {
        withObservationTracking {
            notebooks.publishNotebooks(to: .shared)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeNotebookNames() }
        }
    }

    /// Siri knows the names in «Открыть приложение …» only when it is told.
    private func observeShortcutNames() {
        withObservationTracking {
            _ = miniApps.apps.map(\.title)
            _ = notebooks.notebooks.map(\.title)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeShortcutNames() }
        }
        LamShortcuts.updateAppShortcutParameters()
    }

    func checkSharedInbox() {
        guard LaunchMode.current.usesOwnData, let inbox = SharedInbox.shared,
            !inbox.deliveries().isEmpty
        else { return }
        request = .importShared
    }

    // MARK: - Memory

    /// The optional models are the cheapest thing to give back: they reload
    /// in a second, while losing the chat model would interrupt the user.
    private func observeMemoryPressure() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak voice] in
            AppLog.app.notice("Memory pressure: releasing the optional models")
            // A running call keeps its models.
            for model in VoiceModel.allCases { voice?.unloadVoiceModel(model) }
            Task {
                await NotebookEmbedder.shared.unload()
                await RerankerService.shared.unload()
                await DocumentOCREngine.shared.unload()
                Memory.clearCache()
            }
        }
        source.activate()
        memoryPressure = source
    }

    // MARK: - Quitting

    /// Stops the answer and writes the chats. Returns false when MLX is still
    /// busy: the usual exit would destroy its global objects under it.
    func prepareToQuit() async -> Bool {
        let isIdle = await Task.detached { GPUWorkGate.shared.suspend(waitingUpTo: 5) }.value
        // A download or a web search can still hold the answer.
        model.generationTask?.cancel()
        await model.generationTask?.value
        await notebooks.stopForQuit()
        voice.keepTranscript()
        miniApps.flush()
        await model.flushHistory()
        return isIdle
    }

    // MARK: - Background

    private func observeLifecycle() {
        #if os(iOS)
            let center = NotificationCenter.default
            // `queue: nil` keeps the call synchronous: the GPU has to be idle
            // before this callback returns.
            observers.append(
                center.addObserver(
                    forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.enterBackground() }
                })
            observers.append(
                center.addObserver(
                    forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.becomeActive() }
                })
        #endif
    }

    #if os(iOS)
        private func enterBackground() {
            let application = UIApplication.shared
            var identifier = UIBackgroundTaskIdentifier.invalid
            let finish = {
                guard identifier != .invalid else { return }
                application.endBackgroundTask(identifier)
                identifier = .invalid
            }
            identifier = application.beginBackgroundTask(
                withName: "SaveChats", expirationHandler: finish)
            GPUWorkGate.shared.suspend()
            miniApps.flush()
            Task {
                // The system model goes on answering in the background and may
                // outlive this task, so what there is gets saved first.
                await model.flushHistory()
                // The interrupted answer lands in the transcript first.
                await model.generationTask?.value
                await model.flushHistory()
                finish()
            }
        }

        private func becomeActive() {
            GPUWorkGate.shared.resume()
            notebooks.refreshEnrichment()
        }
    #endif
}
