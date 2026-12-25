import SwiftUI

/// A question or an answer. An answer shows the reasoning, the text with
/// tappable citation numbers, the list of sources, and the passages that were
/// found when the model could not rely on the sources.
struct NotebookMessageView: View {
    let message: NotebookMessage
    let isStreaming: Bool
    let status: String?
    let isReasoningExpanded: Bool
    let onToggleReasoning: () -> Void
    let onCitation: (NotebookCitation) -> Void
    let onSaveNote: () -> Void
    let onRegenerate: (() -> Void)?

    var body: some View {
        if message.role == .user {
            userMessage
        } else {
            assistantMessage
        }
    }

    // MARK: - User

    private var userMessage: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 52)
            UserBubble(text: message.text)
        }
    }

    // MARK: - Assistant

    private var citationNumbers: Set<Int> {
        Set(message.citations.map(\.number))
    }

    private var assistantMessage: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !message.reasoning.isEmpty {
                ReasoningBlock(
                    text: message.reasoning,
                    isStreaming: isStreaming,
                    isWaitingForAnswer: message.text.isEmpty,
                    isExpanded: isReasoningExpanded,
                    onToggle: onToggleReasoning)
            }

            if !message.text.isEmpty {
                FormattedText(
                    text: NotebookCitationLinks.linked(
                        message.text, messageID: message.id, numbers: citationNumbers),
                    isStreaming: isStreaming,
                    suppressesMiniApp: true)
            } else if isStreaming {
                AnswerStatusLine(text: status ?? String(localized: "Думает…"))
            }

            if isStreaming, !message.text.isEmpty, let status {
                Text(status)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
            }

            if !message.citations.isEmpty, !isStreaming {
                citationList(message.citations)
            }

            if !message.fallbackPassages.isEmpty, !isStreaming {
                fallbackSection
            }

            if let error = message.errorMessage {
                AnswerErrorNotice(detail: error, onRetry: onRegenerate)
            }

            if !isStreaming, !message.text.isEmpty {
                footer
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if !message.text.isEmpty {
                Button("Копировать", systemImage: "doc.on.doc") {
                    Clipboard.copy(CitationParser.strippingMarkers(message.text))
                }
                Button("Сохранить в заметки", systemImage: "note.text.badge.plus", action: onSaveNote)
            }
            if let onRegenerate {
                Button("Ответить заново", systemImage: "arrow.clockwise", action: onRegenerate)
            }
        }
    }

    private func citationList(_ citations: [NotebookCitation]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(citations) { citation in
                Button {
                    onCitation(citation)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(citation.number)")
                            .font(LAMFont.badge)
                            .foregroundStyle(LAMColor.onSignal)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Circle().fill(LAMColor.signal))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(citation.sourceTitle)
                                .font(LAMFont.label)
                                .foregroundStyle(LAMColor.textPrimary)
                                .lineLimit(1)
                            Text(Self.location(citation))
                                .font(LAMFont.caption)
                                .foregroundStyle(LAMColor.textTertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        LAMDisclosureIndicator()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .lamPanel(fill: LAMColor.surface)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.lamCard)
                .accessibilityLabel(
                    String(localized: "Источник \(citation.number): \(citation.sourceTitle)"))
            }
        }
    }

    private var fallbackSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardSectionLabel(title: String(localized: "Что нашлось в источниках"))
            ForEach(message.fallbackPassages) { citation in
                Button {
                    onCitation(citation)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.location(citation, includeTitle: true))
                            .font(LAMFont.label)
                            .foregroundStyle(LAMColor.textSecondary)
                            .lineLimit(1)
                        Text(citation.quote.isEmpty ? citation.passage : citation.quote)
                            .font(LAMFont.row)
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(4)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .lamPanel(fill: LAMColor.surface)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.lamCard)
            }
        }
    }

    private var footer: some View {
        AnswerFooter(caption: modeCaption) {
            CopyAction(text: CitationParser.strippingMarkers(message.text))

            if let onRegenerate {
                MessageActionButton(
                    systemImage: "arrow.clockwise",
                    label: String(localized: "Ответить заново"),
                    action: onRegenerate
                )
            }

            MessageActionButton(
                systemImage: "note.text.badge.plus",
                label: String(localized: "Сохранить в заметки"),
                action: onSaveNote
            )
        }
    }

    private var modeCaption: String? {
        switch message.mode {
        case .full: String(localized: "по источникам целиком")
        case .global: String(localized: "обзор по конспектам")
        case .navigation: String(localized: "по указанному месту")
        case .retrieval:
            message.citations.isEmpty ? nil : String(localized: "по найденным фрагментам")
        case .notFound, nil: nil
        }
    }

    static func location(_ citation: NotebookCitation, includeTitle: Bool = false) -> String {
        var parts: [String] = []
        if includeTitle { parts.append(citation.sourceTitle) }
        if let page = citation.page { parts.append(String(localized: "стр. \(page + 1)")) }
        let path = citation.headingPath.droppingTitle(citation.sourceTitle)
        if !path.isEmpty { parts.append(path) }
        return parts.joined(separator: " · ")
    }
}
