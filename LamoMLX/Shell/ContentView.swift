import SwiftUI

#if os(iOS)
    import UIKit
#endif

/// The root screen: the shell with the sidebar, chat navigation and sheets.
///
/// It is thin on purpose. The transcript and its scrolling live in
/// `ConversationView`, the drawer in `DrawerShell`, the model switcher in
/// `ModelSwitcher`, the toolbar in `ChatToolbar`, the dialogs in `ModelAlerts`.
/// The models live in `AppServices`: the window shows them but does not own
/// them. Only the shell's state and the moves between screens stay here.
@MainActor
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase

    let services: AppServices
    private var model: ChatModel { services.model }
    private var notebooks: NotebookController { services.notebooks }
    private var library: ModelLibrary { services.library }
    private var voice: VoiceCallController { services.voice }
    private var miniApps: MiniAppLibrary { services.miniApps }

    /// Full-screen call UI (sheet on macOS) for the voice mode.
    @State private var showsVoice = false
    #if os(iOS)
        /// The mini app on screen.
        @State private var runningApp: MiniApp?
    #else
        @Environment(\.openWindow) private var openWindow
    #endif
    /// The sheet on screen. One value instead of five flags: two sheets cannot be
    /// shown at once, and the type says so.
    @State private var sheet: ActiveSheet?
    /// The sheet to show right after the current one closes. The model picker asks
    /// for the settings but waits until it is closed itself.
    @State private var queuedSheet: ActiveSheet?
    @State private var showsSidebar: Bool = {
        #if os(macOS)
            true
        #else
            false
        #endif
    }()
    /// First launch shows the onboarding once; the chat prepares behind it.
    @State private var showsOnboarding: Bool
    @FocusState private var isInputFocused: Bool

    private let columnWidth: CGFloat = 720
    private var sidebarWidth: CGFloat {
        #if os(macOS)
            280
        #else
            300
        #endif
    }

    init(services: AppServices) {
        self.services = services
        _showsOnboarding = State(
            initialValue: Self.shouldShowOnboarding(
                model: services.model, library: services.library))
    }

    /// Runs the onboarding on a clean install only. Someone who already has
    /// chats, a chosen model or downloaded weights used the app before this
    /// flow existed and should not see it after an update.
    ///
    /// DEBUG override: `LAMOMLX_ONBOARDING=1` forces the flow, `=0` hides it.
    private static func shouldShowOnboarding(
        model: ChatModel, library: ModelLibrary
    ) -> Bool {
        #if DEBUG
            switch ProcessInfo.processInfo.environment["LAMOMLX_ONBOARDING"] {
            case "1": return true
            case "0": return false
            default: break
            }
        #endif

        let defaults = UserDefaults.standard
        if defaults.bool(forKey: OnboardingView.completedKey) { return false }

        let hasPriorUse =
            defaults.string(forKey: ChatModel.variantDefaultsKey) != nil
            || !model.conversations.isEmpty
            || !library.downloadedVariants.isEmpty
        if hasPriorUse {
            defaults.set(true, forKey: OnboardingView.completedKey)
            return false
        }
        return true
    }

    // MARK: - Sheets

    private enum ActiveSheet: Identifiable, Equatable {
        case metrics
        case settings(opensModels: Bool)
        case modelPicker

        var id: String {
            switch self {
            case .metrics: "metrics"
            case .settings(let opensModels): "settings-\(opensModels)"
            case .modelPicker: "model-picker"
            }
        }

        var isSettings: Bool {
            if case .settings = self { return true }
            return false
        }
    }

    /// Came while the model was busy.
    @State private var deferredRequest: AppRequest?

    // MARK: - Body

    var body: some View {
        ZStack {
            rootLayout
                .allowsHitTesting(!showsOnboarding)
                .accessibilityHidden(showsOnboarding)

            if showsOnboarding {
                OnboardingView(model: model, library: library) {
                    finishOnboarding()
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .lamAnimation(LAMMotion.fade, value: showsOnboarding)
        .sensoryFeedback(.impact(weight: .light), trigger: showsSidebar)
        .sensoryFeedback(.selection, trigger: model.variant.id)
        .sheet(item: $sheet, onDismiss: presentQueuedSheet) { sheet in
            sheetContent(sheet)
                .downloadConsent()
        }
        #if os(iOS)
            .fullScreenCover(isPresented: $showsVoice) {
                VoiceCallView(controller: voice)
            }
            .fullScreenCover(item: $runningApp) { app in
                MiniAppScreen(app: app, library: miniApps, actions: services.actions(for: app))
            }
        #else
            .sheet(isPresented: $showsVoice) {
                VoiceCallView(controller: voice)
                    .frame(minWidth: 440, minHeight: 680)
            }
        #endif
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                model.handleSceneBecameActive()
                services.checkSharedInbox()
                voice.setAway(false)
            } else if newPhase == .background {
                voice.setAway(true)
                Task { await model.flushHistory() }
            }
        }
        .onChange(of: services.request, initial: true) { _, request in
            guard let request else { return }
            services.request = nil
            handle(request)
        }
        .onChange(of: model.isGenerating) { _, isGenerating in
            ScreenAwake.set(isGenerating, for: .answer)
        }
        .onChange(of: model.isBusy) { _, isBusy in
            guard !isBusy, let request = deferredRequest else { return }
            deferredRequest = nil
            handle(request)
        }
        .onChange(of: sheet) { old, new in
            // The settings were closed: apply what was changed in them.
            if old?.isSettings == true, new?.isSettings != true {
                model.applySettingsIfNeeded()
            }
        }
        .modelAlerts(model, notebooks: notebooks)
        .onChange(of: model.isReady) { _, _ in notebooks.modelStateChanged() }
        .onChange(of: model.variant.id) { _, _ in notebooks.modelStateChanged() }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: ActiveSheet) -> some View {
        switch sheet {
        case .metrics:
            MetricsView(model: model)
        case .settings(let opensModels):
            SettingsView(
                model: model,
                library: library,
                notebooks: notebooks,
                opensModels: opensModels
            )
        case .modelPicker:
            ModelPickerView(
                model: model,
                library: library,
                onOpenSettings: { queuedSheet = .settings(opensModels: true) },
                onOpenMetrics: { queuedSheet = .metrics }
            )
        }
    }

    private func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: OnboardingView.completedKey)
        showsOnboarding = false
    }

    private func present(_ next: ActiveSheet) {
        isInputFocused = false
        sheet = next
    }

    private func presentQueuedSheet() {
        guard let next = queuedSheet else { return }
        queuedSheet = nil
        sheet = next
    }

    // MARK: - Shell

    /// macOS docks the panel beside the chat. iOS slides it over the
    /// transcript following the finger (see `DrawerShell`).
    @ViewBuilder
    private var rootLayout: some View {
        #if os(macOS)
            HStack(spacing: 0) {
                if showsSidebar {
                    sidebar
                        .frame(width: sidebarWidth)
                        .frame(maxHeight: .infinity)
                        .transition(.move(edge: .leading))

                    Rectangle()
                        .fill(LAMColor.border)
                        .frame(width: 0.75)
                        .ignoresSafeArea()
                }

                chatNavigation
            }
            .background(LAMColor.background)
        #else
            DrawerShell(
                isOpen: $showsSidebar,
                width: sidebarWidth,
                onWillOpen: {
                    if isInputFocused {
                        isInputFocused = false
                    }
                }
            ) {
                chatNavigation
            } sidebar: {
                sidebar
            }
            .background(LAMColor.background.ignoresSafeArea())
        #endif
    }

    private var sidebar: some View {
        ChatSidebarView(
            model: model,
            notebooks: notebooks,
            miniApps: miniApps,
            onNewChat: {
                setSidebar(false)
                startNewChat(focusInput: false)
            },
            onOpenConversation: { id in
                setSidebar(false)
                openConversation(id)
            },
            onOpenNotebook: { id in
                setSidebar(false)
                notebooks.open(id)
            },
            onNewNotebook: {
                setSidebar(false)
                notebooks.createNotebook()
            },
            onOpenApp: { id in
                setSidebar(false)
                openMiniApp(id)
            },
            onEditApp: { id in
                setSidebar(false)
                handle(.editMiniApp(id))
            },
            onNewApp: {
                setSidebar(false)
                handle(.newMiniApp)
            },
            onOpenSettings: {
                setSidebar(false)
                present(.settings(opensModels: false))
            },
            onClose: { setSidebar(false) }
        )
    }

    private var chatNavigation: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .downloading(let progress) where progress > 0 && progress < 1:
                    ModelDownloadView(
                        progress: progress,
                        approximateSize: model.variant.approximateSize
                    ) {
                        model.cancelModelLoad()
                    }
                    .transition(.opacity)
                case .failed(let message):
                    ModelErrorView(
                        message: message,
                        // Resume only an interrupted download; after the files
                        // arrived the failure came from loading them.
                        canResume: model.hasStartedDownload && !model.downloadCompleted
                    ) {
                        model.retry()
                    }
                    .transition(.opacity)
                default:
                    if notebooks.currentID != nil {
                        NotebookView(
                            notebooks: notebooks,
                            columnWidth: columnWidth,
                            isInputFocused: $isInputFocused
                        )
                        .transition(.opacity)
                    } else {
                        // Loading into memory happens behind the chat: the composer,
                        // transcript and scroll position stay exactly where they are.
                        ConversationView(
                            model: model,
                            miniApps: miniApps,
                            isInputFocused: $isInputFocused,
                            columnWidth: columnWidth,
                            onOpenVoice: openVoice,
                            onRunMiniApp: runMiniAppOfChat
                        )
                        .transition(.opacity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LAMColor.background)
            .lamAnimation(LAMMotion.fade, value: containerScreen)
            .navigationTitle(notebooks.current?.title ?? "LamoMLX")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ChatToolbar(
                    model: model,
                    showsSidebar: showsSidebar,
                    onToggleSidebar: { setSidebar(!showsSidebar) },
                    onSwitchModel: {
                        // A notebook answer streams on the same weights.
                        notebooks.stop()
                        library.refresh()
                        present(.modelPicker)
                    },
                    onNewChat: {
                        notebooks.close()
                        startNewChat()
                    }
                )
            }
        }
    }

    /// Which full-screen state the shell shows. Progress ticks keep their own
    /// animation; only swapping between setup and chat fades.
    private var containerScreen: String {
        switch model.phase {
        case .downloading(let progress) where progress > 0 && progress < 1:
            "download"
        case .failed:
            "failure"
        default:
            "chat"
        }
    }

    // MARK: - Actions

    /// Menu commands, shortcuts and shared files end up here.
    private func handle(_ request: AppRequest) {
        switch request {
        case .newChat(let prompt):
            guard !model.isBusy else {
                // The model is loading: ask as soon as it is done.
                deferredRequest = request
                return
            }
            notebooks.close()
            Task {
                await model.startNewChat()
                if let prompt, !prompt.isEmpty {
                    model.draft = prompt
                    model.send()
                } else {
                    isInputFocused = true
                }
            }
        case .newNotebook:
            notebooks.createNotebook()
        case .openNotebook(let id):
            notebooks.open(id)
        case .openMiniApp(let id):
            openMiniApp(id)
        case .editMiniApp(let id):
            guard let app = miniApps.app(id) else { return }
            guard !model.isBusy else {
                deferredRequest = request
                return
            }
            notebooks.close()
            Task {
                await services.openChat(changing: app)
                isInputFocused = true
            }
        case .newMiniApp:
            guard !model.isBusy else {
                deferredRequest = request
                return
            }
            notebooks.close()
            Task {
                await model.startNewChat()
                model.setAgentMode(.code)
                isInputFocused = true
            }
        case .openSettings:
            present(.settings(opensModels: false))
        case .openVoice:
            openVoice()
        case .importShared:
            if let id = notebooks.importShared(from: .shared) { notebooks.open(id) }
        }
    }

    private func openMiniApp(_ id: MiniApp.ID) {
        guard let app = miniApps.app(id) else { return }
        miniApps.opened(id)
        #if os(iOS)
            isInputFocused = false
            sheet = nil
            runningApp = app
        #else
            openWindow(id: MiniAppWindow.id, value: app.id)
        #endif
    }

    private func runMiniAppOfChat() {
        // The person may have taken the app off the shelf and still run it here.
        if let chat = model.currentConversationID {
            miniApps.update(model.miniAppProject, chat: chat, app: model.editedMiniAppID)
        }
        let app = miniApps.app(ofChat: model.currentConversationID)
            ?? miniApps.app(model.editedMiniAppID)
        if let app { openMiniApp(app.id) }
    }

    private func openVoice() {
        // The voice call reuses the loaded weights; a notebook answer in
        // progress must stop before the engine swaps.
        notebooks.stop()
        library.refresh()
        showsVoice = true
    }

    private func setSidebar(_ isVisible: Bool) {
        guard showsSidebar != isVisible else { return }

        if isVisible {
            isInputFocused = false
        }

        withLAMAnimation(LAMMotion.move) {
            showsSidebar = isVisible
        }
    }

    private func startNewChat(focusInput: Bool = true) {
        guard !model.isBusy else { return }
        notebooks.close()
        Task {
            await model.startNewChat()
            if focusInput {
                isInputFocused = true
            }
        }
    }

    private func openConversation(_ id: UUID) {
        guard !model.isBusy else { return }
        notebooks.close()
        Task {
            await model.openConversation(id)
        }
    }
}

#if DEBUG
    #Preview("Разговор") {
        ContentView(services: AppServices(model: .previewWithConversation()))
    }

    #Preview("Пустой чат") {
        ContentView(services: AppServices(model: .preview()))
    }
#endif
