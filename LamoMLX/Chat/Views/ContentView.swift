import SwiftUI

#if os(iOS)
    import UIKit
#endif

@MainActor
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase

    @State private var model: ChatModel
    @State private var library = ModelLibrary()
    /// The transcript position. The geometry watcher below re-pins it to the
    /// bottom whenever content grows and following is on; a user gesture
    /// clears the edge and stops the chase.
    @State private var scrollPosition = ScrollPosition(idType: UUID.self, edge: .bottom)
    /// While true, growing content stays anchored to the bottom.
    @State private var followsOutput = true
    /// The jump control appears only after a deliberate scroll away, so a
    /// small drag does not flash it.
    @State private var showsJumpButton = false
    /// A user gesture moved the transcript. Programmatic scrolls must not
    /// change the follow state when they end.
    @State private var userScrolled = false
    /// The newest user turn, used to tell a sent prompt apart from a streamed
    /// answer: both change the message count, only one should scroll.
    @State private var lastUserMessageID: UUID?
    /// The answer whose top edge should stay visible while it streams. Cleared
    /// as soon as the reader scrolls, so they can move through the text.
    @State private var answerAnchorID: UUID?
    @State private var showsMetrics = false
    @State private var showsSettings = false
    @State private var showsModelPicker = false
    /// The picker asked for Settings; wait for its dismissal before presenting
    /// the next sheet.
    @State private var opensSettingsAfterPicker = false
    /// Settings should start on the model library, not the index.
    @State private var opensModelsInSettings = false
    @State private var showsSidebar: Bool = {
        #if os(macOS)
            true
        #else
            false
        #endif
    }()
    @State private var drawerDrag: CGFloat = 0
    @FocusState private var isInputFocused: Bool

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
            .sensoryFeedback(.impact(weight: .light), trigger: showsSidebar)
            .sensoryFeedback(.selection, trigger: model.variant.id)
            .sheet(isPresented: $showsMetrics) {
                MetricsView(model: model)
            }
            .sheet(
                isPresented: $showsSettings,
                onDismiss: {
                    opensModelsInSettings = false
                }
            ) {
                SettingsView(
                    model: model,
                    library: library,
                    opensModels: opensModelsInSettings
                )
            }
            .sheet(
                isPresented: $showsModelPicker,
                onDismiss: {
                    guard opensSettingsAfterPicker else { return }
                    opensSettingsAfterPicker = false
                    opensModelsInSettings = true
                    showsSettings = true
                }
            ) {
                ModelPickerView(model: model, library: library) {
                    opensSettingsAfterPicker = true
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    model.handleSceneBecameActive()
                } else if newPhase == .background {
                    model.memory.handleAppBackground()
                }
            }
            .onChange(of: showsSettings) { _, isShowing in
                if !isShowing {
                    model.applySettingsIfNeeded()
                }
            }
            .alert(String(localized: "Загрузка не завершена"), isPresented: downloadResumeBinding) {
                Button(String(localized: "Продолжить")) {
                    model.dismissDownloadResumeOffer()
                    model.retry()
                }
                Button(String(localized: "Позже"), role: .cancel) {
                    model.dismissDownloadResumeOffer()
                }
            } message: {
                Text(String(localized: "Можно продолжить с того же места: уже скачанные файлы останутся в кэше."))
            }
            .alert(String(localized: "Не удалось восстановить контекст"), isPresented: sessionErrorBinding) {
                Button("OK", role: .cancel) {
                    model.dismissSessionError()
                }
            } message: {
                Text(
                    model.sessionErrorMessage
                        ?? String(localized: "Чат остался прежним. Попробуйте открыть его ещё раз.")
                )
            }
            .alert(String(localized: "Чувствительные данные"), isPresented: memoryConfirmationBinding) {
                Button(String(localized: "Сохранить на устройстве")) {
                    Task { await model.memory.confirmPendingMemory() }
                }
                Button(String(localized: "Отмена"), role: .cancel) {
                    model.memory.cancelPendingMemory()
                }
            } message: {
                Text(
                    String(
                        localized: "В тексте есть пароль, платёжные, медицинские или другие чувствительные данные. Автоматическая память их не сохраняет — только после вашего подтверждения."
                    )
                )
            }
            .confirmationDialog(
                memoryDestructiveTitle,
                isPresented: memoryDestructiveBinding,
                titleVisibility: .visible,
                presenting: memoryDestructivePrompt
            ) { prompt in
                switch prompt {
                case .forget:
                    Button(String(localized: "Забыть"), role: .destructive) {
                        Task { await model.memory.confirmForget() }
                    }
                    Button(String(localized: "Отмена"), role: .cancel) {
                        model.memory.cancelForget()
                    }
                case .clearAll:
                    Button(String(localized: "Удалить всю память"), role: .destructive) {
                        Task { await model.memory.confirmClearAll() }
                    }
                    Button(String(localized: "Отмена"), role: .cancel) {
                        model.memory.cancelClearAll()
                    }
                }
            } message: { prompt in
                switch prompt {
                case .forget(let items):
                    Text(
                        String(
                            localized: "Будут удалены \(items.count) воспоминаний, включая «\(items.first?.text.prefix(80).description ?? "")»."
                        )
                    )
                case .clearAll:
                    Text(String(localized: "История чатов останется. Это действие нельзя отменить."))
                }
            }
            #if os(iOS)
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: UIApplication.didReceiveMemoryWarningNotification)
                ) { _ in
                    model.memory.handleMemoryPressure()
                }
            #endif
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
    /// While the drawer opens the chat drifts slightly to the right, which gives
    /// the panel depth instead of a flat cut-in.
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
                    .offset(x: drawerProgress * 20)
                    .overlay(alignment: .leading) {
                        if !showsSidebar {
                            edgeSwipeCatcher
                        }
                    }

                Color.black
                    .opacity(Double(drawerProgress) * 0.34)
                    .ignoresSafeArea()
                    .allowsHitTesting(showsSidebar)
                    .onTapGesture { setSidebar(false) }
                    .accessibilityHidden(!showsSidebar)
                    .accessibilityLabel(String(localized: "Закрыть меню"))
                    .accessibilityAddTraits(.isButton)
                    .zIndex(1)

                sidebar
                    .frame(width: sidebarWidth)
                    .frame(maxHeight: .infinity)
                    .offset(x: (drawerProgress - 1) * sidebarWidth)
                    .shadow(
                        color: .black.opacity(0.28 * Double(drawerProgress)),
                        radius: 28, x: 6, y: 0
                    )
                    .allowsHitTesting(showsSidebar)
                    .accessibilityHidden(!showsSidebar)
                    .accessibilityAction(.escape) { setSidebar(false) }
                    .zIndex(2)
                    .simultaneousGesture(closeDrawerGesture)
            }
            .background(LAMColor.background.ignoresSafeArea())
        #endif
    }

    private enum MemoryDestructivePrompt: Identifiable {
        case forget([MemoryItem])
        case clearAll

        var id: String {
            switch self {
            case .forget(let items): "forget-\(items.count)-\(items.first?.id.uuidString ?? "")"
            case .clearAll: "clear-all"
            }
        }
    }

    private var memoryConfirmationBinding: Binding<Bool> {
        Binding(
            get: { model.memory.pendingConfirmation != nil },
            set: { isPresented in
                if !isPresented { model.memory.cancelPendingMemory() }
            }
        )
    }

    private var memoryDestructivePrompt: MemoryDestructivePrompt? {
        if !model.memory.pendingForget.isEmpty {
            return .forget(model.memory.pendingForget)
        }
        if model.memory.pendingClearAll {
            return .clearAll
        }
        return nil
    }

    private var memoryDestructiveBinding: Binding<Bool> {
        Binding(
            get: { memoryDestructivePrompt != nil },
            set: { isPresented in
                if !isPresented {
                    model.memory.cancelForget()
                    model.memory.cancelClearAll()
                }
            }
        )
    }

    private var memoryDestructiveTitle: String {
        if !model.memory.pendingForget.isEmpty {
            return String(localized: "Забыть воспоминания?")
        }
        return String(localized: "Очистить всю память?")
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
                opensModelsInSettings = false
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
                    // Loading into memory happens behind the chat: the composer,
                    // transcript and scroll position stay exactly where they are.
                    conversationView
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LAMColor.background)
            .animation(.easeInOut(duration: 0.22), value: containerScreen)
            .navigationTitle("LamoMLX")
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
                        .accessibilityLabel(showsSidebar ? String(localized: "Скрыть меню") : String(localized: "Показать меню"))
                    }

                    ToolbarItem(placement: .principal) {
                        modelSwitcher
                    }

                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            startNewChat()
                        } label: {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(LAMColor.textPrimary)
                        }
                        .disabled(model.isBusy)
                        .keyboardShortcut("n", modifiers: .command)
                        .help(String(localized: "Новый чат"))
                        .accessibilityLabel(String(localized: "Новый чат"))

                        Button {
                            isInputFocused = false
                            showsMetrics = true
                        } label: {
                            Image(systemName: "gauge.with.dots.needle.67percent")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(LAMColor.textPrimary)
                        }
                        .help(String(localized: "Показатели"))
                        .accessibilityLabel(String(localized: "Показатели"))
                    }
                }
                .chatChromeBackground()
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
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if model.messages.isEmpty, model.pendingPrompt == nil {
                    ConversationEmptyView(willLoadModel: !model.isReady)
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
                            attachments: model.pendingPromptAttachments
                        ),
                        isReasoningExpanded: false
                    )

                    ModelPreparingRow()
                }
            }
            .scrollTargetLayout()
            .frame(maxWidth: columnWidth)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($scrollPosition)
        .scrollDismissesKeyboard(.interactively)
        .softScrollEdges()
        .background(LAMColor.background)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentSize.height
        } action: { _, _ in
            if let answerAnchorID {
                scrollPosition.scrollTo(id: answerAnchorID, anchor: .top)
            } else if followsOutput {
                scrollPosition.scrollTo(edge: .bottom)
            }
        }
        .onScrollPhaseChange { _, phase, context in
            updateScrollFollow(phase, geometry: context.geometry)
        }
        .overlay(alignment: .bottomTrailing) {
            if showsJumpButton {
                scrollToBottomButton()
                    .padding(.trailing, 20)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .animation(.snappy(duration: 0.22), value: showsJumpButton)
        .onChange(of: model.messages.count) { _, _ in
            // A sent turn appends the user message and the empty assistant
            // placeholder together. The assistant streaming into it must not
            // yank a reader who scrolled up, so compare user turns instead of
            // the last role.
            let newestUserID = model.messages.last(where: { $0.role == .user })?.id
            guard newestUserID != lastUserMessageID else { return }
            lastUserMessageID = newestUserID
            // Generation appends the answer in the same update; its anchor
            // already chooses the reading position.
            guard !model.isGenerating else { return }
            followOutput()
        }
        .onChange(of: model.pendingPrompt) { _, prompt in
            guard prompt != nil else { return }
            followOutput()
        }
        .onChange(of: model.currentConversationID) {
            followOutput(animated: false)
        }
        .onChange(of: model.isGenerating) { _, generating in
            if generating {
                anchorAtAnswerStart()
            } else {
                answerAnchorID = nil
                if followsOutput {
                    followOutput()
                }
            }
        }
        .onChange(of: isInputFocused) { _, focused in
            guard focused else { return }
            followOutput()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ChatInputBar(
                draft: $model.draft,
                isFocused: $isInputFocused,
                attachments: model.pendingAttachments,
                allowsVisionAttachments: model.variant.supportsImages,
                canAttachMoreAttachments: model.canAttachMoreAttachments,
                canAttachMoreImages: model.canAttachMoreImages,
                isProcessingAttachments: model.isProcessingAttachments,
                attachmentNotice: model.attachmentNotice,
                isGenerating: model.isGenerating,
                isStopping: model.isStopping,
                canSend: canSend,
                maxWidth: columnWidth,
                onAddImage: { model.attachImage($0) },
                onAddFiles: { model.attachFiles($0) },
                onRemoveAttachment: { model.removePendingAttachment($0) },
                onImportFailed: { model.reportAttachmentImportError($0) },
                onSend: {
                    // The answer should get the full screen, not a keyboard.
                    isInputFocused = false
                    model.send()
                },
                onStop: { model.stop() }
            )
        }
    }

    /// Стеклянная кнопка «вниз». Пока идёт генерация, на ней горит точка:
    /// ответ продолжает приходить ниже экрана.
    private func scrollToBottomButton() -> some View {
        Button {
            followOutput()
        } label: {
            Image(systemName: "arrow.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LAMColor.textPrimary)
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Circle(), interactive: true)
        .overlay(alignment: .topTrailing) {
            if model.isGenerating {
                StatusDot(color: LAMColor.signal, isActive: true)
                    .scaleEffect(1.5)
                    .offset(x: -2, y: 2)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.2), value: model.isGenerating)
        .accessibilityLabel(String(localized: "Прокрутить вниз"))
    }

    // MARK: - Model switcher

    /// Single press target for changing checkpoints: the short family name
    /// and the live phase while the model works.
    private var modelSwitcher: some View {
        Button {
            isInputFocused = false
            library.refresh()
            showsModelPicker = true
        } label: {
            HStack(spacing: 6) {
                StatusDot(color: phaseDotColor, isActive: phaseStyle.isActive)

                Text(modelTitle)
                    .font(LAMFont.label(12))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                    .contentTransition(.opacity)

                if let phaseCaption {
                    Text(phaseCaption)
                        .font(LAMFont.body(10.5))
                        .foregroundStyle(
                            model.phase.isFailure ? LAMColor.danger : LAMColor.textTertiary
                        )
                        .lineLimit(1)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .animation(.easeOut(duration: 0.22), value: phaseCaption)
            .animation(.easeOut(duration: 0.22), value: phaseDotColor)
            .contentShape(Capsule())
        }
        .buttonStyle(ModelSwitcherButtonStyle())
        .animation(.smooth(duration: 0.28), value: model.variant.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Модель \(model.variant.title), \(phaseStyle.label)"))
        .accessibilityHint(String(localized: "Выбрать другую модель"))
        .help(String(localized: "Сменить модель"))
    }

    private var modelTitle: String {
        ModelCatalog.family(for: model.variant)?.title ?? model.variant.title
    }

    /// At rest the family name says enough; the phase appears only while the
    /// model is busy or failed.
    private var phaseCaption: String? {
        if model.isGenerating {
            return String(localized: "отвечает")
        }

        switch model.phase {
        case .downloading(let progress):
            return "\(Int(progress * 100))%"
        case .loading:
            return String(localized: "загрузка")
        case .failed:
            return String(localized: "ошибка")
        case .idle, .ready:
            return nil
        }
    }

    private var phaseStyle: ModelPhaseStyle {
        ModelPhaseStyle(phase: model.phase, isGenerating: model.isGenerating)
    }

    private var phaseDotColor: Color {
        model.isGenerating ? LAMColor.signal : phaseStyle.dot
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
        !model.isBusy && !model.isProcessingAttachments
            && (!model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !model.pendingAttachments.isEmpty)
    }

    /// Reading starts at the top of a new answer, not at its growing tail.
    /// The anchor is re-applied as the row grows, so its first line stays at
    /// the top of the viewport. Scrolling clears it and hands control back to
    /// the reader.
    private func anchorAtAnswerStart() {
        guard let answerID = model.messages.last(where: { $0.role == .assistant })?.id
        else { return }

        followsOutput = false
        showsJumpButton = false
        userScrolled = false
        answerAnchorID = answerID
        scrollPosition.scrollTo(id: answerID, anchor: .top)
    }

    /// Returns the transcript to the bottom for an explicit user action:
    /// sending, focusing the composer, opening a chat, or the jump button.
    /// Content growth stays pinned through the geometry watcher.
    private func followOutput(animated: Bool = true) {
        followsOutput = true
        showsJumpButton = false
        answerAnchorID = nil

        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                scrollPosition.scrollTo(edge: .bottom)
            }
        } else {
            scrollPosition.scrollTo(edge: .bottom)
        }
    }

    /// A user drag stops following immediately, before the next chunk can
    /// pull the transcript back. Release near the bottom re-enables it; a
    /// deliberate scroll away reveals the jump control.
    private func updateScrollFollow(_ phase: ScrollPhase, geometry: ScrollGeometry) {
        switch phase {
        case .interacting:
            userScrolled = true
            followsOutput = false
            answerAnchorID = nil
        case .decelerating:
            userScrolled = true
            answerAnchorID = nil
            if distanceFromBottom(geometry) > 24 {
                followsOutput = false
                showsJumpButton = true
            }
        case .idle:
            guard userScrolled else { break }
            userScrolled = false
            answerAnchorID = nil
            if distanceFromBottom(geometry) <= 24 {
                followsOutput = true
                showsJumpButton = false
                scrollPosition.scrollTo(edge: .bottom)
            } else {
                followsOutput = false
                showsJumpButton = true
            }
        case .tracking, .animating:
            break
        @unknown default:
            break
        }
    }

    private func distanceFromBottom(_ geometry: ScrollGeometry) -> CGFloat {
        max(
            0,
            geometry.contentSize.height - geometry.containerSize.height
                - geometry.contentOffset.y
        )
    }
}

// MARK: - Toolbar chrome

/// Quiet press feedback for the title control: no chrome until touched.
private struct ModelSwitcherButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                Capsule()
                    .fill(LAMColor.surfaceMuted.opacity(configuration.isPressed ? 1 : 0))
            }
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

// MARK: - Status dot

/// Маленькая точка статуса; во время работы мягко пульсирует.
private struct StatusDot: View {
    let color: Color
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if isActive, !reduceMotion {
                Circle()
                    .fill(color)
                    .phaseAnimator([0.35, 1.0]) { content, phase in
                        content
                            .opacity(phase)
                            .scaleEffect(0.7 + 0.3 * phase)
                    } animation: { _ in
                        .easeInOut(duration: 0.7)
                    }
            } else {
                Circle().fill(color)
            }
        }
        .frame(width: 5, height: 5)
        .accessibilityHidden(true)
    }
}

// MARK: - Liquid Glass / chrome helpers

private extension View {
    /// Liquid Glass на iOS 26 / macOS 26, материал на старых системах.
    @ViewBuilder
    func floatingGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(interactive ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(LAMColor.surface.opacity(0.88))
                    shape.stroke(LAMColor.border, lineWidth: 0.75)
                }
            }
            .shadow(color: .black.opacity(0.14), radius: 10, x: 0, y: 3)
        }
    }

    /// На iOS 26+ панель инструментов остаётся прозрачной со стеклом и мягким
    /// затуханием списка под ней; сплошной фон нужен только старым системам.
    @ViewBuilder
    func chatChromeBackground() -> some View {
        #if os(iOS)
            if #available(iOS 26.0, *) {
                self
            } else {
                toolbarBackground(LAMColor.background, for: .navigationBar)
            }
        #elseif os(macOS)
            if #available(macOS 26.0, *) {
                self
            } else {
                toolbarBackground(LAMColor.background, for: .windowToolbar)
            }
        #else
            self
        #endif
    }

    /// Мягкое затухание контента у верхнего и нижнего краёв (iOS 26+).
    @ViewBuilder
    func softScrollEdges() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
    }
}

#Preview("Разговор") {
    ContentView(model: .previewWithConversation())
}

#Preview("Пустой чат") {
    ContentView(model: .preview())
}