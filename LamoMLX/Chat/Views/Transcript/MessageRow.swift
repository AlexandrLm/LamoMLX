import SwiftUI

struct MessageRow: View {
    let message: ChatMessage
    let isReasoningExpanded: Bool
    var onToggleReasoning: () -> Void = {}
    var onRetry: (() -> Void)? = nil
    /// Streams the rest of an answer cut by the token limit.
    var onContinue: (() -> Void)? = nil
    /// Puts a sent user message back into the composer.
    var onEdit: (() -> Void)? = nil
    /// This user message is the one being edited in the composer.
    var isBeingEdited = false
    /// The chat is summarizing its early part before this answer starts.
    var isCompactingContext = false
    /// Width of the transcript column. Media previews use it to stay inside
    /// the reading column on an iPhone without a hard-coded screen width.
    var availableWidth: CGFloat = 360
    /// A project bar owns the launch action in a chat with a mini-app folder.
    var suppressesMiniApp = false
    var areStepsExpanded = false
    var onToggleSteps: () -> Void = {}
    /// Files this answer changed in the mini app.
    var agentCard: AgentCardState? = nil
    var onAgentAction: (AgentCardAction) -> Void = { _ in }

    var body: some View {
        if message.role == .user {
            userMessage
        } else {
            assistantMessage
        }
    }

    // MARK: - User

    private var userMessage: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Spacer(minLength: 52)

            VStack(alignment: .trailing, spacing: 6) {
                if !message.attachments.isEmpty {
                    MessageAttachmentGallery(
                        attachments: message.attachments,
                        maxWidth: attachmentMaxWidth)
                }

                if !message.text.isEmpty {
                    UserBubble(text: message.text, isBeingEdited: isBeingEdited)
                }

                if isBeingEdited {
                    Label(String(localized: "Редактируется"), systemImage: "pencil")
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.accent)
                }
            }
            .contextMenu {
                if !message.text.isEmpty {
                    Button(String(localized: "Копировать"), systemImage: "doc.on.doc") {
                        Clipboard.copy(message.text)
                    }
                }
                if let onEdit {
                    Button(String(localized: "Изменить"), systemImage: "pencil") {
                        onEdit()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Keep the 52 pt leading breathing room of user messages, then cap the
    /// media column so it never turns into a full-width background.
    private var attachmentMaxWidth: CGFloat {
        let width = availableWidth > 0 ? availableWidth : 360
        return min(320, max(160, width - 52))
    }

    // MARK: - Assistant

    private var assistantMessage: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !message.reasoning.isEmpty {
                ReasoningBlock(
                    text: message.reasoning,
                    isStreaming: message.isStreaming,
                    isWaitingForAnswer: message.text.isEmpty,
                    isExpanded: isReasoningExpanded,
                    onToggle: onToggleReasoning
                )
            }

            if !message.toolActivities.isEmpty {
                AnswerSteps(
                    activities: message.toolActivities,
                    isExpanded: areStepsExpanded,
                    onToggle: onToggleSteps
                )
            }

            if !message.text.isEmpty {
                FormattedText(
                    text: message.text,
                    isStreaming: message.isStreaming,
                    suppressesMiniApp: suppressesMiniApp
                )
            } else if message.isStreaming, !isShowingStep {
                AnswerStatusLine(text: streamingCaption)
            }

            if !sources.isEmpty {
                SourceChipsRow(sources: sources)
            }

            if let errorMessage = message.errorMessage {
                AnswerErrorNotice(detail: errorMessage, onRetry: onRetry)
            }

            if let agentCard {
                AgentChangesCard(state: agentCard, onAction: onAgentAction)
            }

            if showsTruncationNotice, !isWaitingForDecision {
                truncationNotice
            }

            if showsFooter {
                footer
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if !message.text.isEmpty {
                Button(String(localized: "Копировать"), systemImage: "doc.on.doc") {
                    Clipboard.copy(message.text)
                }
            }

            if let onRetry, !message.isStreaming {
                Button(String(localized: "Ответить заново"), systemImage: "arrow.clockwise") {
                    onRetry()
                }
            }

            if let onContinue {
                Button(String(localized: "Продолжить ответ"), systemImage: "text.append") {
                    onContinue()
                }
            }
        }
    }

    /// The card of steps already says what is happening.
    private var isShowingStep: Bool {
        message.toolActivities.last?.state == .running
    }

    /// The card with unfinished edits offers to go on by itself.
    private var isWaitingForDecision: Bool {
        if case .pending = agentCard?.status { true } else { false }
    }

    private var streamingCaption: String {
        if isCompactingContext {
            return String(localized: "Пересказывает начало разговора…")
        }
        return message.reasoning.isEmpty
            ? String(localized: "Думает…") : String(localized: "Формулирует ответ…")
    }

    private var sources: [ToolSource] {
        var seen = Set<String>()
        return message.toolActivities
            .flatMap { $0.sources ?? [] }
            .filter { seen.insert($0.canonicalKey).inserted }
    }

    // MARK: - Footer

    private var showsTruncationNotice: Bool {
        message.endedWithoutAnswer || message.stopReason == .length
            || message.stopReason == .interrupted
    }

    /// The error or interruption notice already has "Retry"; a second one below
    /// would be redundant.
    private var noticeOffersRetry: Bool {
        onRetry != nil
            && (message.errorMessage != nil || (showsTruncationNotice && onContinue == nil))
    }

    private var showsFooter: Bool {
        !message.isStreaming && !message.text.isEmpty
    }

    /// Copy, retry and the generation speed.
    private var footer: some View {
        AnswerFooter(caption: message.tokensPerSecond.map(speedCaption)) {
            CopyAction(text: message.text)

            if let onRetry, !noticeOffersRetry {
                MessageActionButton(
                    systemImage: "arrow.clockwise",
                    label: String(localized: "Ответить заново"),
                    action: onRetry
                )
            }
        }
    }

    private func speedCaption(_ tokensPerSecond: Double) -> String {
        let speed = LAMFormat.decimal(tokensPerSecond)
        if let generated = message.generatedTokens, generated > 0 {
            return String(localized: "\(speed) ток/с · \(generated) токенов")
        }
        return String(localized: "\(speed) ток/с")
    }

    // MARK: - Notices

    private var truncationSymbol: String {
        switch message.stopReason {
        case .length: "scissors"
        case .interrupted: "moon.zzz"
        default: "hourglass"
        }
    }

    private var truncationText: String {
        switch message.stopReason {
        case .length:
            String(localized: "Ответ оборван по лимиту токенов")
        case .interrupted:
            String(localized: "Ответ прерван: приложение было свёрнуто")
        default:
            String(localized: "Модель не успела дописать ответ")
        }
    }

    /// Stopped by a limit or lack of time: not an error, hence the `warning` tone
    /// and a compact row with a button on the right.
    private var truncationNotice: some View {
        LAMBannerShell(role: .warning) {
            HStack(spacing: 10) {
                Image(systemName: truncationSymbol)
                    .font(LAMFont.icon(.regular))
                    .foregroundStyle(LAMColor.warning)

                Text(truncationText)
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                if let onContinue {
                    Button(String(localized: "Продолжить")) {
                        onContinue()
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                } else if let onRetry {
                    Button(String(localized: "Повторить")) {
                        onRetry()
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

extension MessageRow: Equatable {
    /// Callbacks are intentionally ignored: they capture the same model and
    /// message id, and comparing them would defeat SwiftUI's row reuse. What
    /// does matter is whether a retry is offered at all: only the newest
    /// answer has one, and the previous answer must lose its button when a
    /// new turn arrives.
    static func == (lhs: MessageRow, rhs: MessageRow) -> Bool {
        lhs.message == rhs.message
            && lhs.isReasoningExpanded == rhs.isReasoningExpanded
            && lhs.availableWidth == rhs.availableWidth
            && lhs.suppressesMiniApp == rhs.suppressesMiniApp
            && (lhs.onRetry == nil) == (rhs.onRetry == nil)
            && (lhs.onContinue == nil) == (rhs.onContinue == nil)
            && (lhs.onEdit == nil) == (rhs.onEdit == nil)
            && lhs.isBeingEdited == rhs.isBeingEdited
            && lhs.areStepsExpanded == rhs.areStepsExpanded
            && lhs.agentCard == rhs.agentCard
            && lhs.isCompactingContext == rhs.isCompactingContext
    }
}
