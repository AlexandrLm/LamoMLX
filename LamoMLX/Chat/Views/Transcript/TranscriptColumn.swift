import SwiftUI

/// The rows of the open chat.
///
/// A streaming answer changes `ChatModel.messages` many times a second. This
/// view reads the array so that `ConversationView` does not have to: only the
/// rows are evaluated again, not the composer, the project bar and the scroll
/// handling around them.
struct TranscriptColumn: View {
    let model: ChatModel
    let columnWidth: CGFloat
    let onEdit: (UUID) -> Void
    let onAgentAction: (UUID, AgentCardAction) -> Void

    /// Measured content width of the transcript, excluding the outer screen
    /// padding. Message media uses it instead of guessing the device width.
    @State private var contentWidth: CGFloat = 0
    /// Answers whose steps are open. Outside the row, so a recycled row does
    /// not close them.
    @State private var expandedSteps: Set<UUID> = []

    var body: some View {
        let messages = model.messages
        let lastID = messages.last?.id
        let showsEmptyState = messages.isEmpty && model.pendingPrompt == nil
        let hasRunnableMiniApp = model.visibleMiniAppProject?.isRunnable == true

        LazyVStack(alignment: .leading, spacing: 0) {
            // Every row spans the whole width and centers its own column.
            // Scrolling to the bottom aligns the view with the leading edge
            // of the rows: with the margins outside of them the transcript
            // slid to the left, on iPad by half of the empty space.
            Group {
                if showsEmptyState {
                    ConversationEmptyView(isLoadingModel: model.isBusy)
                        .transition(.opacity)
                }

                ForEach(messages.enumerated(), id: \.element.id) { index, message in
                    if message.id == model.contextStartID, index > 0 {
                        ContextBoundaryRow(
                            summary: model.contextSummary,
                            hiddenCount: index
                        )
                        .padding(.top, LAMSpace.turn)
                    }

                    MessageRow(
                        message: message,
                        isReasoningExpanded: model.isReasoningExpanded(message.id),
                        onToggleReasoning: { model.toggleReasoning(message.id) },
                        onRetry: retryAction(for: message, isLast: message.id == lastID),
                        onContinue: continueAction(for: message, isLast: message.id == lastID),
                        onEdit: editAction(for: message),
                        isBeingEdited: model.editingMessageID == message.id,
                        isCompactingContext: message.isStreaming && model.isCompactingContext,
                        availableWidth: contentWidth,
                        suppressesMiniApp: hasRunnableMiniApp,
                        areStepsExpanded: expandedSteps.contains(message.id),
                        onToggleSteps: { expandedSteps.formSymmetricDifference([message.id]) },
                        agentCard: model.agentCard(for: message),
                        onAgentAction: { onAgentAction(message.id, $0) }
                    )
                    .equatable()
                    // The answer sits closer to its question than to the next
                    // turn: the transcript reads as pairs, not an even column.
                    .padding(
                        .top,
                        index == 0
                            ? 0 : turnSpacing(after: messages[index - 1].role, before: message.role)
                    )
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
                        availableWidth: contentWidth
                    )
                    .padding(.top, messages.isEmpty ? 0 : LAMSpace.turn)
                    .transition(.opacity)

                    ModelPreparingRow()
                        .padding(.top, LAMSpace.answer)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: columnWidth)
            .padding(.horizontal, LAMSpace.transcript)
            .frame(maxWidth: .infinity)
        }
        .lamAnimation(LAMMotion.fade, value: showsEmptyState)
        .lamAnimation(LAMMotion.fade, value: model.pendingPrompt != nil)
        .scrollTargetLayout()
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.width
        } action: { width in
            contentWidth = min(columnWidth, width - 2 * LAMSpace.transcript)
        }
    }

    /// Distance between turns and inside a "question — answer" pair.
    private func turnSpacing(
        after previous: ChatMessage.Role, before role: ChatMessage.Role
    ) -> CGFloat {
        previous == .user && role == .assistant ? LAMSpace.answer : LAMSpace.turn
    }

    // MARK: - Actions

    private func retryAction(for message: ChatMessage, isLast: Bool) -> (() -> Void)? {
        guard isLast, message.role == .assistant, !message.isStreaming else { return nil }
        return { model.retry(message.id) }
    }

    private func continueAction(for message: ChatMessage, isLast: Bool) -> (() -> Void)? {
        guard isLast, model.isReady, !model.isGenerating, model.canContinue(message.id) else {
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
        return { onEdit(message.id) }
    }
}

/// Tells the transcript that the user asked something new. It is a view of its
/// own for the same reason as `TranscriptColumn`: it reads `messages`.
struct NewQuestionObserver: View {
    let model: ChatModel
    let onNewQuestion: () -> Void

    var body: some View {
        // A sent turn appends the user message and the empty assistant
        // placeholder together. The assistant streaming into it must not yank
        // a reader who scrolled up, so user turns are compared, not the count.
        Color.clear
            .onChange(of: model.messages.last(where: { $0.role == .user })?.id) { _, _ in
                onNewQuestion()
            }
            .accessibilityHidden(true)
    }
}
