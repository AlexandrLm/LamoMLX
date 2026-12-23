import SwiftUI

/// A citation from an answer: the exact passage of the source with the phrase
/// highlighted, and a way to its place in the document.
struct NotebookCitationSheet: View {
    let notebooks: NotebookController
    let citation: NotebookCitation

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    passage
                    if citation.support < 0.5, citation.support > 0 {
                        Label(
                            "Совпадение с ответом неполное: проверьте формулировку в источнике.",
                            systemImage: "exclamationmark.circle"
                        )
                        .font(LAMFont.label(12))
                        .foregroundStyle(LAMColor.warning)
                    }
                    if let source = notebooks.source(citation.sourceID) {
                        NavigationLink {
                            NotebookDocumentView(
                                notebooks: notebooks, source: source,
                                focus: .init(citation: citation))
                        } label: {
                            Label("Открыть в документе", systemImage: "doc.text.magnifyingglass")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LAMColor.accent)
                    } else {
                        Text("Источник удалён из блокнота.")
                            .font(LAMFont.label(13))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                }
                .padding(20)
            }
            .background(LAMColor.background)
            .navigationTitle(String(localized: "Источник \(citation.number)"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheetCloseToolbar()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(citation.sourceTitle)
                .font(LAMFont.label(16))
                .foregroundStyle(LAMColor.textPrimary)
            let location = NotebookMessageView.location(citation)
            if !location.isEmpty {
                Text(location)
                    .font(LAMFont.micro(12))
                    .foregroundStyle(LAMColor.textTertiary)
            }
        }
    }

    private var passage: some View {
        Text(Self.highlighted(citation.passage, quote: citation.quote))
            .font(LAMFont.body(16))
            .lineSpacing(4)
            .foregroundStyle(LAMColor.textPrimary)
            .textSelection(.enabled)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
                    .fill(LAMColor.surface))
    }

    /// The quote is a sentence of the passage; it is tinted so the eye lands
    /// on the part the answer relied on.
    static func highlighted(_ passage: String, quote: String) -> AttributedString {
        var attributed = AttributedString(passage)
        let needle = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, let range = attributed.range(of: needle) else { return attributed }
        attributed[range].backgroundColor = LAMColor.wash(LAMColor.signal, 0.35)
        attributed[range].font = LAMFont.label(16)
        return attributed
    }
}

// MARK: - Source detail

/// The card of a source: summary, topics, contents and the document itself.
struct NotebookSourceDetailView: View {
    let notebooks: NotebookController
    let sourceID: UUID

    var body: some View {
        if let source = notebooks.source(sourceID) {
            content(source)
        } else {
            ContentUnavailableView("Источник удалён", systemImage: "doc.questionmark")
        }
    }

    private func content(_ source: NotebookSource) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label(source.title, systemImage: source.kind.symbolName)
                        .font(LAMFont.label(16))
                    if let url = source.url, let link = URL(string: url) {
                        Link(url, destination: link)
                            .font(LAMFont.micro(12))
                            .lineLimit(1)
                    }
                    Text(details(source))
                        .font(LAMFont.micro(12))
                        .foregroundStyle(LAMColor.textTertiary)
                }
            }

            if source.status == .ready {
                Section {
                    NavigationLink {
                        NotebookDocumentView(notebooks: notebooks, source: source, focus: nil)
                    } label: {
                        Label("Открыть документ", systemImage: "doc.text.magnifyingglass")
                    }
                }
            } else if let error = source.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(LAMColor.danger)
                    Button("Повторить") { notebooks.retrySource(source) }
                }
            }

            if let summary = source.summary {
                Section("Конспект") {
                    Text(summary)
                        .font(LAMFont.body(15))
                        .textSelection(.enabled)
                    if !source.topics.isEmpty {
                        Text(source.topics.joined(separator: " · "))
                            .font(LAMFont.label(13))
                            .foregroundStyle(LAMColor.textSecondary)
                    }
                    if let model = source.summaryModelID {
                        Text("Составлен моделью \(Self.modelName(model))")
                            .font(LAMFont.micro(11))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                }
            } else if source.status == .ready {
                Section("Конспект") {
                    if notebooks.enrichingSourceIDs.contains(source.id) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Модель составляет конспект…")
                        }
                    } else {
                        Button("Составить конспект", systemImage: "text.append") {
                            notebooks.writeGuide(for: source)
                        }
                    }
                }
            }

            let sections = notebooks.sections(of: source).filter { !$0.title.isEmpty }
            if sections.count > 1 {
                Section("Оглавление") {
                    ForEach(sections, id: \.ordinal) { section in
                        NavigationLink {
                            NotebookDocumentView(
                                notebooks: notebooks, source: source,
                                focus: .init(section: section))
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(section.title)
                                    .font(LAMFont.body(14))
                                    .lineLimit(2)
                                if let summary = section.summary {
                                    Text(summary)
                                        .font(LAMFont.micro(11))
                                        .foregroundStyle(LAMColor.textTertiary)
                                        .lineLimit(2)
                                }
                            }
                            .padding(.leading, CGFloat(max(0, section.level - 1)) * 12)
                        }
                    }
                }
            }
        }
        .navigationTitle(source.title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func details(_ source: NotebookSource) -> String {
        var parts: [String] = []
        if source.pageCount > 0 { parts.append(String(localized: "\(source.pageCount) стр.")) }
        parts.append(String(localized: "\(LAMFormat.decimal(source.tokenCount)) токенов"))
        if let language = source.language {
            parts.append(Locale.current.localizedString(forLanguageCode: language) ?? language)
        }
        if source.ocrMode == .model { parts.append(String(localized: "распознано OvisOCR3")) }
        return parts.joined(separator: " · ")
    }

    static func modelName(_ id: String) -> String {
        ModelCatalog.variants.first { $0.id == id }?.title ?? id
    }
}
