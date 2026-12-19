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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if message.role == .user {
            userMessage
        } else {
            assistantMessage
        }
    }

    // MARK: - User

    /// Пузырь с чуть меньшим скруглением у нижнего угла со стороны автора:
    /// сообщение «растёт» из правого края, как в привычных мессенджерах.
    private var bubbleShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 20,
            bottomLeadingRadius: 20,
            bottomTrailingRadius: 7,
            topTrailingRadius: 20,
            style: .continuous
        )
    }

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
                    Text(message.text)
                        .font(LAMFont.body(16))
                        .lineSpacing(3)
                        .foregroundStyle(LAMColor.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(bubbleShape.fill(LAMColor.surface))
                        .overlay(
                            bubbleShape.strokeBorder(
                                isBeingEdited ? LAMColor.accent : LAMColor.border,
                                lineWidth: isBeingEdited ? 1.5 : 0.75))
                }

                if isBeingEdited {
                    Label(String(localized: "Редактируется"), systemImage: "pencil")
                        .font(LAMFont.mono(10.5))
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
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(message.toolActivities) { activity in
                        ToolActivityRow(activity: activity)
                    }
                }
            }

            if !message.text.isEmpty {
                FormattedText(
                    text: message.text,
                    isStreaming: message.isStreaming,
                    suppressesMiniApp: suppressesMiniApp
                )
            } else if message.isStreaming {
                streamingStatus
            }

            if !sources.isEmpty {
                SourceChipsRow(sources: sources)
            }

            if let errorMessage = message.errorMessage {
                errorNotice(errorMessage)
            }

            if showsTruncationNotice {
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
                Button(String(localized: "Повторить ответ"), systemImage: "arrow.clockwise") {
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

    /// Пока ответа нет: волна точек и подпись с бликом.
    private var streamingStatus: some View {
        HStack(spacing: 9) {
            LAMActivityDots(active: true)

            Text(streamingCaption)
            .font(LAMFont.mono(11))
            .foregroundStyle(LAMColor.textSecondary)
            .shimmering(active: !reduceMotion)
        }
        .padding(.vertical, 3)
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
    }

    /// Кнопка «Повторить» уже есть в уведомлении об ошибке или обрыве; второй
    /// такой же внизу была бы лишней.
    private var noticeOffersRetry: Bool {
        onRetry != nil
            && (message.errorMessage != nil || (showsTruncationNotice && onContinue == nil))
    }

    private var showsFooter: Bool {
        !message.isStreaming && !message.text.isEmpty
    }

    /// Тихая строка действий под готовым ответом: копировать, повторить и
    /// скорость генерации. Раньше действия прятались в долгом нажатии.
    private var footer: some View {
        HStack(spacing: 0) {
            CopyAction(text: message.text)

            if let onRetry, !noticeOffersRetry {
                MessageActionButton(
                    systemImage: "arrow.clockwise",
                    label: String(localized: "Повторить ответ"),
                    action: onRetry
                )
            }

            if let tokensPerSecond = message.tokensPerSecond {
                Text(speedCaption(tokensPerSecond))
                    .font(LAMFont.micro(9.5))
                    .tracking(0.5)
                    .foregroundStyle(LAMColor.textTertiary)
                    .padding(.leading, 8)
            }

            Spacer(minLength: 0)
        }
        // Иконки имеют внутренние поля, поэтому визуально выравниваем их
        // по левому краю текста ответа.
        .padding(.leading, -8)
        .padding(.top, -2)
    }

    private func speedCaption(_ tokensPerSecond: Double) -> String {
        let speed = LAMFormat.decimal(tokensPerSecond)
        if let generated = message.generatedTokens, generated > 0 {
            return String(localized: "\(speed) ТОК/С · \(generated) ТОКЕНОВ")
        }
        return String(localized: "\(speed) ТОК/С")
    }

    // MARK: - Notices

    /// Ошибка: тон `danger` помогает заметить её в длинной ленте.
    private func errorNotice(_ detail: String) -> some View {
        LAMBannerShell(role: .danger, cornerRadius: LAMRadius.control) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(LAMColor.danger)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "Ответ не завершён"))
                        .font(LAMFont.label(12))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(detail)
                        .font(LAMFont.body(13))
                        .foregroundStyle(LAMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let onRetry {
                        Button(String(localized: "Повторить")) {
                            onRetry()
                        }
                        .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Обрыв по лимиту или нехватке времени: не ошибка, поэтому тон `warning`
    /// и компактная строка с кнопкой справа.
    private var truncationNotice: some View {
        LAMBannerShell(role: .warning, cornerRadius: LAMRadius.control) {
            HStack(spacing: 10) {
                Image(systemName: message.stopReason == .length ? "scissors" : "hourglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(LAMColor.warning)

                Text(
                    message.stopReason == .length
                        ? String(localized: "Ответ оборван по лимиту токенов")
                        : String(localized: "Модель не успела дописать ответ")
                )
                .font(LAMFont.mono(10.5))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                if let onContinue {
                    Button(String(localized: "Продолжить")) {
                        onContinue()
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                } else if let onRetry {
                    Button(String(localized: "Повторить")) {
                        onRetry()
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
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
            && lhs.isCompactingContext == rhs.isCompactingContext
    }
}

// MARK: - Actions

/// Иконка-действие под ответом: тихая, пока её не нажали.
private struct MessageActionButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        LAMIconButton(label: label, pressScale: 0.88) {
            action()
        } icon: {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(LAMColor.textTertiary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
    }
}

/// Копирование с подтверждением: иконка меняется на галочку и обратно.
private struct CopyAction: View {
    let text: String

    @State private var copied = false

    var body: some View {
        LAMIconButton(
            label: copied
                ? String(localized: "Скопировано") : String(localized: "Копировать"),
            pressScale: 0.88
        ) {
            Clipboard.copy(text)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                copied = false
            }
        } icon: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(
                    copied ? LAMColor.textPrimary : LAMColor.textTertiary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
    }
}

