import SwiftUI

@MainActor
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase

    @State private var model: ChatModel
    @State private var library = ModelLibrary()
    @State private var isPinnedToBottom = true
    @State private var showsMetrics = false
    @State private var showsSettings = false
    @State private var showsSidebar: Bool = {
        #if os(macOS)
            true
        #else
            false
        #endif
    }()
    @State private var drawerDrag: CGFloat = 0
    @FocusState private var isInputFocused: Bool

    private let bottomID = "conversation-bottom"
    private let columnWidth: CGFloat = 720
    private var sidebarWidth: CGFloat {
        #if os(macOS)
            280
        #else
            300
        #endif
    }

    init(model: ChatModel) {
        _model = State(initialValue: model)
    }

    init() {
        _model = State(initialValue: ChatModel())
    }

    var body: some View {
        rootLayout
            .sheet(isPresented: $showsMetrics) {
                MetricsView(model: model)
            }
            .sheet(isPresented: $showsSettings) {
                SettingsView(model: model, library: library)
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    model.handleSceneBecameActive()
                }
            }
            .onChange(of: showsSettings) { _, isShowing in
                if !isShowing {
                    model.applySettingsIfNeeded()
                }
            }
            .alert("Загрузка не завершена", isPresented: downloadResumeBinding) {
                Button("Продолжить") {
                    model.dismissDownloadResumeOffer()
                    model.retry()
                }
                Button("Позже", role: .cancel) {
                    model.dismissDownloadResumeOffer()
                }
            } message: {
                Text("Можно продолжить с того же места: уже скачанные файлы останутся в кэше.")
            }
            .alert("Не удалось восстановить контекст", isPresented: sessionErrorBinding) {
                Button("OK", role: .cancel) {
                    model.dismissSessionError()
                }
            } message: {
                Text(
                    model.sessionErrorMessage
                        ?? "Чат остался прежним. Попробуйте открыть его ещё раз."
                )
            }
            .task {
                #if DEBUG
                    if CommandLine.arguments.contains("--smoke-test") {
                        await model.runSmokeTest()
                    }
                    if CommandLine.arguments.contains("--tools-smoke-test") {
                        await AgentTools.runSmokeTest()
                    }
                    if CommandLine.arguments.contains("--vl-smoke-test") {
                        await InferenceEngine().runVisionSmokeTest()
                    }
                #endif
            }
    }

    // MARK: - Shell

    /// macOS docks the floating panel beside the chat. iOS slides it over the
    /// transcript, following the finger, with tap-outside and swipe-left to close.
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
            ZStack(alignment: .leading) {
                chatNavigation
                    .overlay(alignment: .leading) {
                        if !showsSidebar {
                            edgeSwipeCatcher
                        }
                    }

                Color.black
                    .opacity(Double(drawerProgress) * 0.32)
                    .ignoresSafeArea()
                    .allowsHitTesting(showsSidebar)
                    .onTapGesture { setSidebar(false) }
                    .zIndex(1)

                sidebar
                    .frame(width: sidebarWidth)
                    .frame(maxHeight: .infinity)
                    .offset(x: (drawerProgress - 1) * sidebarWidth)
                    .allowsHitTesting(showsSidebar)
                    .accessibilityHidden(!showsSidebar)
                    .zIndex(2)
                    .simultaneousGesture(closeDrawerGesture)
            }
        #endif
    }

    private var sidebar: some View {
        ChatSidebarView(
            model: model,
            onNewChat: {
                setSidebar(false)
                startNewChat(focusInput: false)
            },
            onOpenConversation: { id in
                setSidebar(false)
                openConversation(id)
            },
            onOpenSettings: {
                isInputFocused = false
                setSidebar(false)
                showsSettings = true
            },
            onOpenMetrics: {
                isInputFocused = false
                setSidebar(false)
                showsMetrics = true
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
                    )
                case .failed(let message):
                    ModelErrorView(
                        message: message,
                        // Resume only an interrupted download; after the files
                        // arrived the failure came from loading them.
                        canResume: model.hasStartedDownload && !model.downloadCompleted
                    ) {
                        model.retry()
                    }
                default:
                    // Loading into memory happens behind the chat: the composer,
                    // transcript and scroll position stay exactly where they are.
                    conversationView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LAMColor.background)
            .navigationTitle(model.variant.title)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            toggleSidebar()
                        } label: {
                            Image(systemName: "sidebar.left")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(LAMColor.textPrimary)
                        }
                        .keyboardShortcut("s", modifiers: [.command, .shift])
                        .accessibilityLabel(showsSidebar ? "Скрыть меню" : "Показать меню")
                    }

                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 3) {
                            Text(model.variant.title)
                                .font(LAMFont.label(12))
                                .foregroundStyle(LAMColor.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)

                            Text(statusLabel)
                                .font(LAMFont.micro(8.5))
                                .tracking(1.2)
                                .textCase(.uppercase)
                                .foregroundStyle(LAMColor.textTertiary)
                                .lineLimit(1)
                        }
                    }

                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            startNewChat()
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(LAMColor.textPrimary)
                        }
                        .disabled(model.isBusy)
                        .keyboardShortcut("n", modifiers: .command)
                        .accessibilityLabel("Новый чат")

                        Menu {
                            Button {
                                isInputFocused = false
                                showsSettings = true
                            } label: {
                                Label("Настройки", systemImage: "gearshape")
                            }

                            Button {
                                isInputFocused = false
                                showsMetrics = true
                            } label: {
                                Label(
                                    "Показатели",
                                    systemImage: "gauge.with.dots.needle.67percent"
                                )
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(LAMColor.textPrimary)
                        }
                        .accessibilityLabel("Ещё")
                    }
                }
                #if os(iOS)
                    .toolbarBackground(LAMColor.background, for: .navigationBar)
                #elseif os(macOS)
                    .toolbarBackground(LAMColor.background, for: .windowToolbar)
                #endif
        }
    }

    // MARK: - Drawer gestures

    #if os(iOS)
        private var drawerProgress: CGFloat {
            let base: CGFloat = showsSidebar ? 0 : -sidebarWidth
            return min(1, max(0, 1 + (base + drawerDrag) / sidebarWidth))
        }

        private var edgeSwipeCatcher: some View {
            Color.clear
                .frame(width: 24)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(openDrawerGesture)
                .accessibilityHidden(true)
        }

        private var openDrawerGesture: some Gesture {
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    guard !showsSidebar else { return }
                    guard value.translation.width > 0,
                        abs(value.translation.width) > abs(value.translation.height)
                    else { return }

                    if isInputFocused {
                        isInputFocused = false
                    }

                    drawerDrag = min(sidebarWidth, value.translation.width)
                }
                .onEnded { value in
                    guard !showsSidebar else { return }

                    let isHorizontal =
                        value.translation.width > abs(value.translation.height)
                    let shouldOpen =
                        value.translation.width > 72
                        || value.predictedEndTranslation.width > 180

                    withAnimation(.snappy(duration: 0.26)) {
                        if isHorizontal, shouldOpen {
                            showsSidebar = true
                        }
                        drawerDrag = 0
                    }
                }
        }

        private var closeDrawerGesture: some Gesture {
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    guard showsSidebar else { return }
                    guard abs(value.translation.width) > abs(value.translation.height)
                    else { return }

                    drawerDrag = min(0, max(-sidebarWidth, value.translation.width))
                }
                .onEnded { value in
                    guard showsSidebar else { return }

                    let isHorizontal =
                        abs(value.translation.width) > abs(value.translation.height)
                    let shouldClose =
                        value.translation.width < -72
                        || value.predictedEndTranslation.width < -180

                    withAnimation(.snappy(duration: 0.26)) {
                        if isHorizontal, shouldClose {
                            showsSidebar = false
                        }
                        drawerDrag = 0
                    }
                }
        }
    #endif

    // MARK: - Conversation

    private var conversationView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    if model.messages.isEmpty, model.pendingPrompt == nil {
                        ConversationEmptyView(
                            willLoadModel: !model.isReady,
                            modelSummary:
                                "\(model.variant.title) · \(model.variant.approximateSize)"
                        )
                    }

                    ForEach(model.messages) { message in
                        MessageRow(
                            message: message,
                            isReasoningExpanded: model.isReasoningExpanded(message.id),
                            onToggleReasoning: { model.toggleReasoning(message.id) },
                            onRetry: retryAction(for: message)
                        )
                        .equatable()
                        .id(message.id)
                    }

                    // The first prompt is kept out of the transcript until the
                    // checkpoint is ready. Showing it here makes sending feel
                    // instant instead of swapping in a loading screen.
                    if let pendingPrompt = model.pendingPrompt {
                        MessageRow(
                            message: ChatMessage(
                                role: .user,
                                text: pendingPrompt,
                                images: model.pendingPromptImages
                            ),
                            isReasoningExpanded: false
                        )

                        ModelPreparingRow()
                    }

                    Color.clear
                        .frame(height: 1)
                        .id(bottomID)
                }
                .frame(maxWidth: columnWidth)
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LAMColor.background)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    >= geometry.contentSize.height - 44
            } action: { _, pinned in
                isPinnedToBottom = pinned
            }
            .overlay(alignment: .bottomTrailing) {
                if !isPinnedToBottom {
                    Button {
                        isPinnedToBottom = true
                        scrollToBottom(proxy, animated: true)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LAMColor.textPrimary)
                            .frame(width: 36, height: 36)
                            .background(
                                Circle().fill(LAMColor.surface)
                            )
                            .overlay(
                                Circle().strokeBorder(LAMColor.border, lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 20)
                    .padding(.bottom, 10)
                    .accessibilityLabel("Прокрутить вниз")
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .animation(.snappy(duration: 0.2), value: isPinnedToBottom)
            .onChange(of: model.messages.count) {
                // A new message is the user's own turn or a fresh answer;
                // always take them to it.
                isPinnedToBottom = true
                scrollToBottom(proxy, animated: true)
            }
            .onChange(of: model.pendingPrompt) {
                guard model.pendingPrompt != nil else { return }
                isPinnedToBottom = true
                scrollToBottom(proxy, animated: true)
            }
            .onChange(of: model.currentConversationID) {
                isPinnedToBottom = true
                scrollToBottom(proxy)
            }
            .onChange(of: model.scrollTick) {
                guard isPinnedToBottom else { return }
                scrollToBottom(proxy)
            }
            .onChange(of: isInputFocused) { _, focused in
                if focused {
                    isPinnedToBottom = true
                    scrollToBottom(proxy, animated: true)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ChatInputBar(
                    draft: $model.draft,
                    isFocused: $isInputFocused,
                    images: model.pendingImages,
                    canAttachImages: model.variant.supportsImages,
                    isGenerating: model.isGenerating,
                    isStopping: model.isStopping,
                    canSend: canSend,
                    maxWidth: columnWidth,
                    onAddImage: { model.attachImage($0) },
                    onRemoveImage: { model.removePendingImage($0) },
                    onSend: { model.send() },
                    onStop: { model.stop() }
                )
            }
        }
    }

    private var statusLabel: String {
        if model.isGenerating {
            return "thinking"
        }
        switch model.phase {
        case .idle:
            return "idle"
        case .downloading:
            return "loading"
        case .loading:
            return "loading"
        case .failed:
            return "error"
        case .ready:
            return "ready"
        }
    }

    // MARK: - Actions

    private func toggleSidebar() {
        setSidebar(!showsSidebar)
    }

    private func setSidebar(_ isVisible: Bool) {
        guard showsSidebar != isVisible else { return }

        if isVisible {
            isInputFocused = false
        }

        withAnimation(.snappy(duration: 0.26)) {
            showsSidebar = isVisible
            drawerDrag = 0
        }
    }

    private func startNewChat(focusInput: Bool = true) {
        guard !model.isBusy else { return }
        Task {
            await model.startNewChat()
            if focusInput {
                isInputFocused = true
            }
        }
    }

    private func openConversation(_ id: UUID) {
        guard !model.isBusy else { return }
        Task {
            await model.openConversation(id)
        }
    }

    private func retryAction(for message: ChatMessage) -> (() -> Void)? {
        guard message.role == .assistant,
            message.id == model.messages.last?.id,
            !message.isStreaming
        else { return nil }

        return { model.retry(message.id) }
    }

    private var sessionErrorBinding: Binding<Bool> {
        Binding(
            get: { model.sessionErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    model.dismissSessionError()
                }
            }
        )
    }

    private var downloadResumeBinding: Binding<Bool> {
        Binding(
            get: { model.offersDownloadResume },
            set: { isPresented in
                if !isPresented {
                    model.dismissDownloadResumeOffer()
                }
            }
        )
    }

    private var canSend: Bool {
        !model.isBusy
            && (!model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !model.pendingImages.isEmpty)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = false) {
        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(bottomID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomID, anchor: .bottom)
        }
    }
}

#Preview("Разговор") {
    ContentView(model: .previewWithConversation())
}

#Preview("Пустой чат") {
    ContentView(model: .preview())
}
