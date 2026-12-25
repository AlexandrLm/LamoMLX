import SwiftUI

/// The notebook's questions and answers with the composer. Citation numbers
/// are `lamocite://<message>/<number>` links that open the citation sheet.
struct NotebookConversationView: View {
    @Bindable var notebooks: NotebookController
    let columnWidth: CGFloat
    @FocusState.Binding var isInputFocused: Bool
    let onCitation: (NotebookCitation) -> Void
    let onShowSources: (() -> Void)?
    let onOpenSource: (NotebookSource) -> Void
    let onShowAudio: () -> Void

    @State private var position = ScrollPosition()
    @State private var expandedReasoning: Set<UUID> = []
    @State private var importRequest: NotebookImportKind?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                NotebookCover(
                    notebooks: notebooks, onShowSources: onShowSources, onOpenSource: onOpenSource)
                    .padding(.bottom, LAMSpace.section)

                if notebooks.messages.isEmpty {
                    NotebookGuideView(
                        notebooks: notebooks,
                        onImport: { importRequest = $0 },
                        onOpenSource: onOpenSource,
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
                    .padding(.top, spacing(before: message))
                    .id(message.id)
                }
            }
            .frame(maxWidth: columnWidth)
            .padding(.horizontal, LAMSpace.transcript)
            .padding(.top, 24)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(notebooks.messages.isEmpty ? .top : .bottom)
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NotebookComposer(
                notebooks: notebooks, isFocused: $isInputFocused, maxWidth: columnWidth,
                onShowSources: onShowSources)
        }
        .onChange(of: notebooks.messages.count) { _, count in
            withLAMAnimation(LAMMotion.move) { position.scrollTo(edge: restingEdge(count)) }
        }
        .onChange(of: notebooks.currentID) { _, _ in
            position.scrollTo(edge: restingEdge(notebooks.messages.count))
        }
        .environment(\.openURL, OpenURLAction { url in open(url) })
        .notebookImport(notebooks, request: $importRequest)
    }

    /// A conversation is read from its end, the guide from its beginning.
    private func restingEdge(_ count: Int) -> Edge { count == 0 ? .top : .bottom }

    /// An answer sits closer to its question than to the next one.
    private func spacing(before message: NotebookMessage) -> CGFloat {
        guard message.id != notebooks.messages.first?.id else { return 0 }
        return message.role == .assistant ? LAMSpace.answer : LAMSpace.turn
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

enum NotebookSelection {
    /// How many of the ready sources the next answer reads.
    static func caption(_ sources: [NotebookSource]) -> String? {
        let ready = sources.filter(\.isSearchable)
        guard ready.count > 1 else { return nil }
        let selected = ready.filter(\.isSelected).count
        return selected == ready.count
            ? String(localized: "Ответ по всем источникам (\(ready.count))")
            : String(localized: "Ответ по \(selected) из \(ready.count) источников")
    }
}

// MARK: - Composer

struct NotebookComposer: View {
    @Bindable var notebooks: NotebookController
    @FocusState.Binding var isFocused: Bool
    let maxWidth: CGFloat
    /// `nil` where the list of sources is already next to the chat.
    let onShowSources: (() -> Void)?

    @Namespace private var glassNamespace

    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.bubble, style: .continuous)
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
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
            }

            GlassEffectContainer(spacing: 6) {
                HStack(alignment: .bottom, spacing: 8) {
                    if let onShowSources, !notebooks.sources.isEmpty {
                        sourcesButton(onShowSources)
                    }

                    TextField(
                        "",
                        text: $notebooks.draft,
                        prompt: Text(placeholder).foregroundStyle(LAMColor.textTertiary),
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(LAMFont.body)
                    .foregroundStyle(LAMColor.textPrimary)
                    .tint(LAMColor.accent)
                    .lineLimit(1...6)
                    .focused($isFocused)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: ComposerActionButton.side)
                    .floatingGlass(in: fieldShape)
                    .glassEffectID("field", in: glassNamespace)
                    .contentShape(fieldShape)
                    .onTapGesture { isFocused = true }
                    .onSubmit(send)
                    .submitLabel(.send)
                    .disabled(notebooks.sources.isEmpty)

                    // As in the chat: no button while there is nothing to send.
                    if notebooks.isAnswering || notebooks.canSend {
                        ComposerActionButton(
                            isAnswering: notebooks.isAnswering,
                            isStopping: notebooks.isStopping,
                            canSend: notebooks.canSend,
                            onSend: send,
                            onStop: { notebooks.stop() }
                        )
                        .keyboardShortcut(.return, modifiers: .command)
                        .glassMorph("action", in: glassNamespace)
                    }
                }
            }
            .lamAnimation(LAMMotion.morph, value: notebooks.isAnswering || notebooks.canSend)
            .overlay(alignment: .bottomLeading) {
                // Glass is drawn over the overlays of its own container.
                if onShowSources != nil { sourcesCount }
            }
        }
        .frame(maxWidth: maxWidth)
        .padding(.horizontal, LAMSpace.screen)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    /// Stands where the chat has its plus. The number is how many sources the
    /// next answer will read.
    private func sourcesButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "books.vertical")
                .font(LAMFont.icon(.large))
                .foregroundStyle(LAMColor.textPrimary)
                .frame(width: ComposerActionButton.side, height: ComposerActionButton.side)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Circle(), interactive: true)
        .glassEffectID("sources", in: glassNamespace)
        .accessibilityLabel(String(localized: "Источники"))
        .accessibilityValue(NotebookSelection.caption(notebooks.sources) ?? "")
    }

    @ViewBuilder
    private var sourcesCount: some View {
        let count = notebooks.readySelectedSources.count
        if count > 0 {
            Text("\(count)")
                .font(LAMFont.badge)
                .monospacedDigit()
                .foregroundStyle(LAMColor.onSignal)
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 18)
                .background(Capsule().fill(LAMColor.signal))
                .contentTransition(.numericText())
                .lamAnimation(LAMMotion.fade, value: count)
                .frame(width: ComposerActionButton.side + 4, alignment: .trailing)
                .padding(.bottom, ComposerActionButton.side - 14)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Only when an answer would miss something: "all of them" is the rule.
    private var selectionCaption: String? {
        let ready = notebooks.sources.filter(\.isSearchable)
        guard ready.contains(where: \.isSelected), !ready.allSatisfy(\.isSelected) else {
            return nil
        }
        return NotebookSelection.caption(notebooks.sources)
    }

    private func send() {
        guard notebooks.canSend else { return }
        notebooks.send()
    }
}
