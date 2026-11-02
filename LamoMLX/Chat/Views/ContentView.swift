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
    @FocusState private var isInputFocused: Bool

    private let bottomID = "conversation-bottom"
    private let columnWidth: CGFloat = 720
    private let drawerWidth: CGFloat = 300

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
            .task {
                #if DEBUG
                    if CommandLine.arguments.contains("--smoke-test") {
                        await model.runSmokeTest()
                    }
                    if CommandLine.arguments.contains("--tools-smoke-test") {
                        await AgentTools.runSmokeTest()
                    }
                #endif
            }
    }

    // MARK: - Shell

    /// On macOS the sidebar is docked beside the chat. On iOS it slides over the
    /// transcript like the ChatGPT app, closing on a tap outside or a swipe left.
    @ViewBuilder
    private var rootLayout: some View {
        #if os(macOS)
            HStack(spacing: 0) {
                if showsSidebar {
                    sidebar
                        .frame(width: 288)
                        .transition(.move(edge: .leading).combined(with: .opacity))

                    Divider()
                }

                chatNavigation
            }
            .animation(.snappy(duration: 0.24), value: showsSidebar)
        #else
            ZStack(alignment: .leading) {
                chatNavigation

                if showsSidebar {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                        .onTapGesture { setSidebar(false) }
                        .transition(.opacity)
                        .zIndex(1)

                    sidebar
                        .frame(width: drawerWidth)
                        .frame(maxHeight: .infinity)
                        .shadow(color: .black.opacity(0.16), radius: 24, x: 8)
                        .transition(.move(edge: .leading))
                        .zIndex(2)
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 20)
                                .onEnded { value in
                                    if value.translation.width < -60,
                                        abs(value.translation.height) < 90
                                    {
                                        setSidebar(false)
                                    }
                                }
                        )
                }
            }
            .animation(.snappy(duration: 0.26), value: showsSidebar)
        #endif
    }

    private var sidebar: some View {
        ChatSidebarView(
            model: model,
            onNewChat: {
                setSidebar(false)
                startNewChat()
            },
            onOpenConversation: { id in
                setSidebar(false)
                openConversation(id)
            },
            onOpenSettings: {
                setSidebar(false)
                showsSettings = true
            },
            onOpenMetrics: {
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
                        canResume: model.hasStartedDownload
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
            .navigationTitle(ChatModel.appTitle)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            toggleSidebar()
                        } label: {
                            Image(systemName: "sidebar.left")
                        }
                        .keyboardShortcut("s", modifiers: [.command, .shift])
                        .accessibilityLabel(showsSidebar ? "Скрыть меню" : "Показать меню")
                    }

                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            startNewChat()
                        } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        .disabled(model.isBusy)
                        .keyboardShortcut("n", modifiers: .command)
                        .accessibilityLabel("Новый чат")

                        Menu {
                            Button {
                                showsSettings = true
                            } label: {
                                Label("Настройки", systemImage: "gearshape")
                            }

                            Button {
                                showsMetrics = true
                            } label: {
                                Label(
                                    "Показатели",
                                    systemImage: "gauge.with.dots.needle.67percent"
                                )
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("Ещё")
                    }
                }
        }
    }

    // MARK: - Conversation

    private var conversationView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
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
                        .id(message.id)
                    }

                    // The first prompt is kept out of the transcript until the
                    // checkpoint is ready. Showing it here makes sending feel
                    // instant instead of swapping in a loading screen.
                    if let pendingPrompt = model.pendingPrompt {
                        MessageRow(
                            message: ChatMessage(role: .user, text: pendingPrompt),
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
                .padding(.top, 20)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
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
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 38, height: 38)
                            .glassEffect(.regular.interactive(), in: Circle())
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
                    isGenerating: model.isGenerating,
                    isStopping: model.isStopping,
                    canSend: canSend,
                    maxWidth: columnWidth,
                    onSend: { model.send() },
                    onStop: { model.stop() }
                )
            }
        }
    }

    // MARK: - Actions

    private func toggleSidebar() {
        showsSidebar.toggle()
    }

    private func setSidebar(_ isVisible: Bool) {
        guard showsSidebar != isVisible else { return }
        showsSidebar = isVisible
    }

    private func startNewChat() {
        guard !model.isBusy else { return }
        Task {
            await model.startNewChat()
            isInputFocused = true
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
            && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
