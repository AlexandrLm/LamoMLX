import SwiftUI

/// Лента сообщений с композером и всей логикой прокрутки.
///
/// Положение ленты ведёт `ScrollPosition`. Пока включено следование, рост
/// содержимого удерживает нижний край. Ответ, который стримится, показывается
/// с первой строки: якорь `answerAnchorID` держит его верх в окне, пока читатель
/// сам не прокрутит. Любой жест пользователя снимает и следование, и якорь.
struct ConversationView: View {
    @Bindable var model: ChatModel
    var isInputFocused: FocusState<Bool>.Binding
    let columnWidth: CGFloat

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
    /// An animated programmatic scroll is running. The geometry watcher must
    /// not restart it on every streamed token; it pins once when it ends.
    @State private var isAnimatingScroll = false
    /// The newest user turn, used to tell a sent prompt apart from a streamed
    /// answer: both change the message count, only one should scroll.
    @State private var lastUserMessageID: UUID?
    /// The answer whose top edge should stay visible while it streams. Cleared
    /// as soon as the reader scrolls, so they can move through the text.
    @State private var answerAnchorID: UUID?
    /// Measured content width of the transcript, excluding the outer screen
    /// padding. Message media uses it instead of guessing the device width.
    @State private var transcriptWidth: CGFloat = 0
    /// Links tapped inside the answer stay in the app, so sources remain easy
    /// to check without losing the conversation.
    @State private var browserDestination: BrowserDestination?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Files in chat mode and the full agent workspace in code mode.
    @State private var projectSheet: ProjectSheet?

    /// What fixes the transcript position: content height, viewport height and
    /// the bottom inset under the composer. When the composer grows by a line
    /// or the keyboard appears, the last message must not slide underneath.
    private struct ScrollMetrics: Equatable {
        var contentHeight: CGFloat
        var containerHeight: CGFloat
        var bottomInset: CGFloat
    }

    private var showsEmptyState: Bool {
        model.messages.isEmpty && model.pendingPrompt == nil
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if showsEmptyState {
                    ConversationEmptyView(willLoadModel: !model.isReady)
                        .transition(.opacity)
                }

                ForEach(Array(model.messages.enumerated()), id: \.element.id) { index, message in
                    if message.id == model.contextStartID, index > 0 {
                        ContextBoundaryRow(
                            summary: model.contextSummary,
                            hiddenCount: index
                        )
                        .padding(.top, Self.turnGap)
                    }

                    MessageRow(
                        message: message,
                        isReasoningExpanded: model.isReasoningExpanded(message.id),
                        onToggleReasoning: { model.toggleReasoning(message.id) },
                        onRetry: retryAction(for: message),
                        onContinue: continueAction(for: message),
                        onEdit: editAction(for: message),
                        isBeingEdited: model.editingMessageID == message.id,
                        isCompactingContext: message.isStreaming && model.isCompactingContext,
                        availableWidth: transcriptWidth,
                        suppressesMiniApp: hasRunnableMiniApp
                    )
                    .equatable()
                    // The answer sits closer to its question than to the next
                    // turn: the transcript reads as pairs, not an even column.
                    .padding(.top, turnSpacing(before: index, message: message))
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
                        isReasoningExpanded: false,
                        availableWidth: transcriptWidth
                    )
                    .padding(.top, model.messages.isEmpty ? 0 : Self.turnGap)
                    .transition(.opacity)

                    ModelPreparingRow()
                        .padding(.top, Self.pairGap)
                        .transition(.opacity)
                }
            }
            .lamAnimation(.easeOut(duration: 0.25), value: showsEmptyState)
            .lamAnimation(.easeOut(duration: 0.2), value: model.pendingPrompt != nil)
            .scrollTargetLayout()
            .frame(maxWidth: columnWidth)
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.width
            } action: { width in
                transcriptWidth = width
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($scrollPosition)
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .background(LAMColor.background)
        .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
            ScrollMetrics(
                contentHeight: geometry.contentSize.height,
                containerHeight: geometry.containerSize.height,
                bottomInset: geometry.contentInsets.bottom
            )
        } action: { _, _ in
            keepPosition()
        }
        .onScrollPhaseChange { _, phase, context in
            updateScrollFollow(phase, geometry: context.geometry)
        }
        .overlay(alignment: .bottomTrailing) {
            if showsJumpButton {
                jumpButton
                    .padding(.trailing, 20)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .lamAnimation(.snappy(duration: 0.22), value: showsJumpButton)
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
        .onChange(of: isInputFocused.wrappedValue) { _, focused in
            guard focused else { return }
            followOutput()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let project = model.visibleMiniAppProject,
                    project.isRunnable
                {
                    MiniAppProjectBar(
                        project: project,
                        notice: model.agentRunNotice,
                        agentMode: model.agentMode,
                        showsAgentModeSwitch: model.agentRuntimeEnabled,
                        canChangeAgentMode: !model.isGenerating && !model.isBusy,
                        isStaged: model.miniAppProject == nil,
                        onSetAgentMode: { model.setAgentMode($0) },
                        onOpenProject: {
                            isInputFocused.wrappedValue = false
                            projectSheet =
                                model.agentMode == .code ? .workspace : .files
                        }
                    )
                    .frame(maxWidth: columnWidth)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }

                ComposerContextStrip(
                    isEditing: model.editingMessageID != nil,
                    fill: model.contextFill,
                    contextTokens: model.settings.contextTokens,
                    summarizedCount: model.summarizedMessageCount,
                    onCancelEditing: { model.cancelEditing() }
                )
                .frame(maxWidth: columnWidth)
                .padding(.horizontal, 20)
                .padding(.top, 6)

                composer
            }
        }
        .sheet(item: $projectSheet) { sheet in
            switch sheet {
            case .files:
                MiniAppProjectFilesView(model: model)
                    .largeSheetChrome()
            case .workspace:
                AgentWorkspaceView(model: model)
                    .largeSheetChrome()
            }
        }
        .environment(
            \.openURL,
            OpenURLAction { url in
                openLink(url)
            }
        )
        .inAppBrowser($browserDestination)
    }

    /// Only web links belong in the reader. Custom schemes keep the system
    /// behaviour, and settings sheets are outside this environment so their
    /// Hugging Face links still open in the user's browser.
    private func openLink(_ url: URL) -> OpenURLAction.Result {
        guard let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        else { return .systemAction }

        isInputFocused.wrappedValue = false
        browserDestination = BrowserDestination(url: url)
        return .handled
    }

    // MARK: - Spacing

    /// Distance between turns and inside a "question — answer" pair.
    private static let turnGap: CGFloat = 30
    private static let pairGap: CGFloat = 14

    private func turnSpacing(before index: Int, message: ChatMessage) -> CGFloat {
        guard index > 0 else { return 0 }
        let previous = model.messages[index - 1]
        return previous.role == .user && message.role == .assistant
            ? Self.pairGap : Self.turnGap
    }

    // MARK: - Composer

    private var composer: some View {
        ChatInputBar(
            draft: $model.draft,
            isFocused: isInputFocused,
            attachments: model.pendingAttachments,
            allowsVisionAttachments: model.variant.supportsImages,
            canAttachMoreAttachments: model.canAttachMoreAttachments,
            canAttachMoreImages: model.canAttachMoreImages,
            isProcessingAttachments: model.isProcessingAttachments,
            attachmentNotice: model.attachmentNotice,
            isGenerating: model.isGenerating,
            isStopping: model.isStopping,
            canSend: canSend,
            networkToolsEnabled: model.networkToolsEnabled,
            maxWidth: columnWidth,
            onAddImage: { model.attachImage($0) },
            onAddFiles: { model.attachFiles($0) },
            onRemoveAttachment: { model.removePendingAttachment($0) },
            onImportFailed: { model.reportAttachmentImportError($0) },
            onSetNetworkTools: { model.setNetworkToolsEnabled($0) },
            onSend: {
                // The answer should get the full screen, not a keyboard.
                isInputFocused.wrappedValue = false
                model.send()
            },
            onStop: { model.stop() }
        )
    }

    private var hasRunnableMiniApp: Bool {
        model.visibleMiniAppProject?.isRunnable == true
    }

    private enum ProjectSheet: String, Identifiable {
        case files
        case workspace

        var id: String { rawValue }
    }

    private var canSend: Bool {
        !model.isBusy && !model.isProcessingAttachments
            && (!model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !model.pendingAttachments.isEmpty)
    }

    private func continueAction(for message: ChatMessage) -> (() -> Void)? {
        guard model.isReady, !model.isGenerating, model.canContinue(message.id) else {
            return nil
        }
        return { model.continueAnswer(message.id) }
    }

    /// Any sent question can be edited while nothing is generating; sending
    /// the edit drops the turns after it.
    private func editAction(for message: ChatMessage) -> (() -> Void)? {
        guard message.role == .user, !model.isGenerating, model.pendingPrompt == nil else {
            return nil
        }
        return {
            model.beginEditing(message.id)
            isInputFocused.wrappedValue = true
        }
    }

    private func retryAction(for message: ChatMessage) -> (() -> Void)? {
        guard message.role == .assistant,
            message.id == model.messages.last?.id,
            !message.isStreaming
        else { return nil }

        return { model.retry(message.id) }
    }

    // MARK: - Jump button

    /// Стеклянная кнопка «вниз». Пока идёт генерация, на ней горит точка:
    /// ответ продолжает приходить ниже экрана.
    private var jumpButton: some View {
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
                LAMSignalDot(color: LAMColor.accent, diameter: 5, pulses: true)
                    .scaleEffect(1.5)
                    .offset(x: -2, y: 2)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .lamAnimation(.snappy(duration: 0.2), value: model.isGenerating)
        .accessibilityLabel(String(localized: "Прокрутить вниз"))
    }

    // MARK: - Scroll following

    /// Holds the transcript in place after any size change: content grew,
    /// the viewport changed, or the inset under the composer changed. No
    /// animation, so the feed does not chase every token, and skip while an
    /// animated scroll is running so it is not restarted every frame.
    private func keepPosition() {
        guard !isAnimatingScroll else { return }

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if let answerAnchorID {
                scrollPosition.scrollTo(id: answerAnchorID, anchor: .top)
            } else if followsOutput {
                scrollPosition.scrollTo(edge: .bottom)
            }
        }
    }

    /// Reading starts at the top of a new answer, not at its growing tail.
    /// The anchor is re-applied as the row grows, so its first line stays at
    /// the top of the viewport. Scrolling clears it and hands control back to
    /// the reader.
    private func anchorAtAnswerStart() {
        guard let answer = model.messages.last(where: { $0.role == .assistant }) else { return }
        // A continued answer already has text: follow its tail instead of
        // jumping back to where it began.
        guard answer.text.isEmpty else {
            followOutput()
            return
        }
        let answerID = answer.id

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

        if animated, !reduceMotion {
            withAnimation(.smooth(duration: 0.3)) {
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
            isAnimatingScroll = false
            userScrolled = true
            followsOutput = false
            answerAnchorID = nil
        case .decelerating:
            isAnimatingScroll = false
            userScrolled = true
            answerAnchorID = nil
            if distanceFromBottom(geometry) > 24 {
                followsOutput = false
                showsJumpButton = true
            }
        case .idle:
            isAnimatingScroll = false
            guard userScrolled else {
                // The animated scroll finished; content may have grown while
                // it ran, so pin it once more.
                keepPosition()
                break
            }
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
        case .animating:
            isAnimatingScroll = true
        case .tracking:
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
