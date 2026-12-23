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

    private var bubbleShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 20, bottomLeadingRadius: 20, bottomTrailingRadius: 7,
            topTrailingRadius: 20, style: .continuous)
    }

    private var userMessage: some View {
        HStack {
            Spacer(minLength: 52)
            Text(message.text)
                .font(LAMFont.body(16))
                .lineSpacing(3)
                .foregroundStyle(LAMColor.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(bubbleShape.fill(LAMColor.surface))
                .overlay(bubbleShape.strokeBorder(LAMColor.border, lineWidth: 0.75))
        }
    }

    // MARK: - Assistant

    private var citationNumbers: Set<Int> {
        Set(message.citations.map(\.number))
    }

    private var assistantMessage: some View {
        VStack(alignment: .leading, spacing: 12) {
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
                HStack(spacing: 9) {
                    LAMActivityDots(active: true)
                    Text(status ?? String(localized: "Думает…"))
                        .font(LAMFont.label(13))
                        .foregroundStyle(LAMColor.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }

            if isStreaming, !message.text.isEmpty, let status {
                Text(status)
                    .font(LAMFont.micro(11))
                    .foregroundStyle(LAMColor.textTertiary)
            }

            if !message.citations.isEmpty, !isStreaming {
                citationList(message.citations)
            }

            if !message.fallbackPassages.isEmpty, !isStreaming {
                fallbackSection
            }

            if let error = message.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(LAMFont.label(13))
                    .foregroundStyle(LAMColor.danger)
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
                            .font(LAMFont.data(11))
                            .foregroundStyle(LAMColor.onSignal)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Circle().fill(LAMColor.signal))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(citation.sourceTitle)
                                .font(LAMFont.label(13))
                                .foregroundStyle(LAMColor.textPrimary)
                                .lineLimit(1)
                            Text(Self.location(citation))
                                .font(LAMFont.micro(11))
                                .foregroundStyle(LAMColor.textTertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                            .fill(LAMColor.surface))
                    .contentShape(Rectangle())
                }
                .buttonStyle(LAMPressableStyle(shape: .rounded(LAMRadius.control)))
                .accessibilityLabel(
                    String(localized: "Источник \(citation.number): \(citation.sourceTitle)"))
            }
        }
    }

    private var fallbackSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Что нашлось в источниках")
                .font(LAMFont.micro(10))
                .tracking(1)
                .textCase(.uppercase)
                .foregroundStyle(LAMColor.textTertiary)
            ForEach(message.fallbackPassages) { citation in
                Button {
                    onCitation(citation)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.location(citation, includeTitle: true))
                            .font(LAMFont.label(12))
                            .foregroundStyle(LAMColor.textSecondary)
                            .lineLimit(1)
                        Text(citation.quote.isEmpty ? citation.passage : citation.quote)
                            .font(LAMFont.body(14))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(4)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                            .strokeBorder(LAMColor.border, lineWidth: 0.75))
                    .contentShape(Rectangle())
                }
                .buttonStyle(LAMPressableStyle(shape: .rounded(LAMRadius.control)))
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if let caption = modeCaption {
                Text(caption)
                    .font(LAMFont.micro(11))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            Spacer(minLength: 0)
            Button {
                Clipboard.copy(CitationParser.strippingMarkers(message.text))
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .accessibilityLabel(String(localized: "Копировать"))
            Button(action: onSaveNote) {
                Image(systemName: "note.text.badge.plus")
            }
            .accessibilityLabel(String(localized: "Сохранить в заметки"))
            if let onRegenerate {
                Button(action: onRegenerate) {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(String(localized: "Ответить заново"))
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .foregroundStyle(LAMColor.textTertiary)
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
