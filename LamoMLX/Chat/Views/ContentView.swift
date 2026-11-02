import SwiftUI

@MainActor
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase

    @State private var model: ChatModel
    @State private var library = ModelLibrary()
    @State private var isPinnedToBottom = true
    @State private var showsMetrics = false
    @State private var showsSettings = false
    @FocusState private var isInputFocused: Bool

    private let bottomID = "conversation-bottom"
    private let columnWidth: CGFloat = 720

    init(model: ChatModel) {
        _model = State(initialValue: model)
    }

    init() {
        _model = State(initialValue: ChatModel())
    }

    var body: some View {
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
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            showsSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Настройки")

                        Button {
                            showsMetrics = true
                        } label: {
                            Image(systemName: "gauge.with.dots.needle.67percent")
                        }
                        .accessibilityLabel("Показатели")

                        if model.isReady {
                            Button {
                                Task { await model.clearConversation() }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .disabled(
                                model.messages.isEmpty || model.isGenerating || model.isBusy)
                            .accessibilityLabel("Очистить чат")
                        }
                    }
                }
        }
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
