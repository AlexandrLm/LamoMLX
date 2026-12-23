import SwiftUI

/// The notebook's questions and answers with the composer. Citation numbers
/// are `lamocite://<message>/<number>` links that open the citation sheet.
struct NotebookConversationView: View {
    @Bindable var notebooks: NotebookController
    let columnWidth: CGFloat
    @FocusState.Binding var isInputFocused: Bool
    let onCitation: (NotebookCitation) -> Void
    let onShowSources: (() -> Void)?
    let onShowAudio: () -> Void

    @State private var position = ScrollPosition(edge: .bottom)
    @State private var expandedReasoning: Set<UUID> = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if notebooks.messages.isEmpty {
                    NotebookGuideView(
                        notebooks: notebooks,
                        onShowSources: onShowSources,
                        onShowAudio: onShowAudio,
                        onAsk: { question in
                            notebooks.draft = question
                            notebooks.send()
                        })
                }

                ForEach(notebooks.messages) { message in
                    NotebookMessageView(
                        message: message,
                        isStreaming: notebooks.isAnswering && message.id == notebooks.messages.last?.id,
                        status: message.id == notebooks.messages.last?.id ? notebooks.status : nil,
                        isReasoningExpanded: expandedReasoning.contains(message.id),
                        onToggleReasoning: { toggleReasoning(message.id) },
                        onCitation: onCitation,
                        onSaveNote: { notebooks.saveNote(from: message) },
                        onRegenerate: notebooks.isAnswering
                            ? nil : { notebooks.regenerate(message.id) })
                    .id(message.id)
                }
            }
            .frame(maxWidth: columnWidth)
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NotebookComposer(
                notebooks: notebooks, isFocused: $isInputFocused, maxWidth: columnWidth)
        }
        .onChange(of: notebooks.messages.count) { _, _ in
            withAnimation(.snappy(duration: 0.25)) { position.scrollTo(edge: .bottom) }
        }
        .environment(\.openURL, OpenURLAction { url in open(url) })
    }

    private func toggleReasoning(_ id: UUID) {
        if expandedReasoning.contains(id) {
            expandedReasoning.remove(id)
        } else {
            expandedReasoning.insert(id)
        }
    }

    private func open(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == NotebookCitationLinks.scheme else { return .systemAction }
        guard let (messageID, number) = NotebookCitationLinks.parse(url),
            let message = notebooks.messages.first(where: { $0.id == messageID }),
            let citation = (message.citations + message.fallbackPassages)
                .first(where: { $0.number == number })
        else { return .handled }
        isInputFocused = false
        onCitation(citation)
        return .handled
    }
}

/// Turns `[n]` markers into links that the regular Markdown renderer shows.
enum NotebookCitationLinks {
    static let scheme = "lamocite"

    static func linked(_ text: String, messageID: UUID, numbers: Set<Int>) -> String {
        guard !numbers.isEmpty,
            let regex = try? NSRegularExpression(pattern: #"\[(\d{1,3})\](?!\()"#)
        else { return text }
        var result = text
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let whole = Range(match.range, in: result),
                let digits = Range(match.range(at: 1), in: result),
                let number = Int(result[digits]), numbers.contains(number)
            else { continue }
            result.replaceSubrange(
                whole, with: "[\(number)](\(scheme)://\(messageID.uuidString)/\(number))")
        }
        return result
    }

    static func parse(_ url: URL) -> (UUID, Int)? {
        guard let host = url.host(), let id = UUID(uuidString: host),
            let number = Int(url.lastPathComponent)
        else { return nil }
        return (id, number)
    }
}

// MARK: - Composer

struct NotebookComposer: View {
    @Bindable var notebooks: NotebookController
    @FocusState.Binding var isFocused: Bool
    let maxWidth: CGFloat

    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.composer, style: .continuous)
    }

    private var placeholder: String {
        if notebooks.sources.isEmpty {
            return String(localized: "Сначала добавьте источники")
        }
        if notebooks.readySelectedSources.isEmpty {
            return notebooks.isProcessingSources
                ? String(localized: "Источники обрабатываются…")
                : String(localized: "Отметьте источники для ответа")
        }
        return String(localized: "Вопрос по источникам")
    }

    var body: some View {
        VStack(spacing: 6) {
            if let caption = selectionCaption {
                Text(caption)
                    .font(LAMFont.micro(11))
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
            }

            GlassEffectContainer(spacing: 10) {
                HStack(alignment: .bottom, spacing: 10) {
                    TextField(placeholder, text: $notebooks.draft, axis: .vertical)
                        .font(LAMFont.body(16))
                        .lineLimit(1...8)
                        .textFieldStyle(.plain)
                        .focused($isFocused)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: 46)
                        .floatingGlass(in: fieldShape)
                        .onSubmit(send)
                        .submitLabel(.send)
                        .disabled(notebooks.sources.isEmpty)

                    actionButton
                }
            }
        }
        .frame(maxWidth: maxWidth)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
    }

    private var selectionCaption: String? {
        let ready = notebooks.sources.filter { $0.status == .ready }
        guard ready.count > 1 else { return nil }
        let selected = ready.filter(\.isSelected).count
        return selected == ready.count
            ? String(localized: "Ответ по всем источникам (\(ready.count))")
            : String(localized: "Ответ по \(selected) из \(ready.count) источников")
    }

    @ViewBuilder
    private var actionButton: some View {
        if notebooks.isAnswering {
            Button {
                notebooks.stop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .floatingGlass(in: Circle(), interactive: true)
            .disabled(notebooks.isStopping)
            .accessibilityLabel(String(localized: "Остановить"))
        } else {
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(notebooks.canSend ? LAMColor.onSignal : LAMColor.textTertiary)
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .floatingGlass(
                in: Circle(), tint: notebooks.canSend ? LAMColor.signal : nil, interactive: true)
            .disabled(!notebooks.canSend)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel(String(localized: "Спросить"))
        }
    }

    private func send() {
        guard notebooks.canSend else { return }
        notebooks.send()
    }
}
