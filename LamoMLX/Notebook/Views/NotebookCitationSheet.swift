import SwiftUI

/// A citation from an answer: the exact passage of the source with the phrase
/// highlighted, and a way to its place in the document.
struct NotebookCitationSheet: View {
    let notebooks: NotebookController
    let citation: NotebookCitation

    var body: some View {
        NavigationStack {
            SettingsScreen(title: String(localized: "Источник \(citation.number)")) {
                VStack(alignment: .leading, spacing: LAMSpace.cards) {
                    header
                    passage
                    if citation.support < 0.5, citation.support > 0 {
                        LAMBanner(
                            role: .warning,
                            message: String(
                                localized:
                                    "Совпадение с ответом неполное: проверьте формулировку в источнике."
                            ))
                    }
                    if let source = notebooks.source(citation.sourceID) {
                        NavigationLink {
                            NotebookDocumentView(
                                notebooks: notebooks, source: source,
                                focus: .init(citation: citation))
                        } label: {
                            Text("Открыть в документе")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(LAMPrimaryButtonStyle())
                    } else {
                        LAMBanner(
                            role: .info, message: String(localized: "Источник удалён из блокнота."))
                    }
                }
            }
            .sheetCloseToolbar()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            NotebookSourceMark(
                format: notebooks.source(citation.sourceID)?.format ?? .text, side: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(citation.sourceTitle)
                    .font(LAMFont.heading)
                    .foregroundStyle(LAMColor.textPrimary)
                let location = NotebookMessageView.location(citation)
                if !location.isEmpty {
                    Text(location)
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var passage: some View {
        Group {
            if citation.passage.contains(/(?m)^\|\s*:?-{3}/) {
                FormattedText(text: citation.passage, compact: true, suppressesMiniApp: true)
            } else {
                Text(Self.highlighted(citation.passage, quote: citation.quote))
                    .font(LAMFont.body)
                    .lineSpacing(4)
                    .foregroundStyle(LAMColor.textPrimary)
                    .textSelection(.enabled)
            }
        }
        .lamCard()
    }

    /// The quote is a sentence of the passage; it is tinted so the eye lands
    /// on the part the answer relied on.
    static func highlighted(_ passage: String, quote: String) -> AttributedString {
        var attributed = AttributedString(passage)
        let needle = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, let range = attributed.range(of: needle) else { return attributed }
        attributed[range].backgroundColor = LAMColor.wash(LAMColor.signal, 0.35)
        attributed[range].font = LAMFont.body.weight(.semibold)
        return attributed
    }
}

// MARK: - Source detail

/// The card of a source: summary, topics, contents and the document itself.
struct NotebookSourceDetailView: View {
    let notebooks: NotebookController
    let sourceID: UUID
    @State private var sections: [SourceSection] = []

    var body: some View {
        if let source = notebooks.source(sourceID) {
            content(source)
        } else {
            EmptyStateCard(
                icon: "doc.questionmark",
                title: String(localized: "Источник удалён"),
                message: String(localized: "Его больше нет в этом блокноте.")
            )
            .frame(maxHeight: .infinity)
            .background(LAMColor.background)
        }
    }

    private func content(_ source: NotebookSource) -> some View {
        SettingsScreen(title: String(localized: "Источник")) {
            LazyVStack(alignment: .leading, spacing: 0) {
                identity(source)

                if source.summary != nil || source.status == .ready {
                    SettingsSectionLabel(title: String(localized: "Конспект"))
                    guide(source)
                }

                if sections.count > 1 {
                    SettingsSectionLabel(title: String(localized: "Оглавление"))
                    // A book has hundreds of sections, so the rows stay lazy
                    // and each draws its own part of the group.
                    ForEach(sections, id: \.ordinal) { section in
                        sectionRow(section, of: source)
                            .settingsGroupRow(
                                isFirst: section.ordinal == sections.first?.ordinal,
                                isLast: section.ordinal == sections.last?.ordinal)
                    }
                }
            }
        }
        .task(id: ContentsKey(status: source.status, summary: source.summary)) {
            sections = await notebooks.sections(of: source).filter { !$0.title.isEmpty }
        }
    }

    /// The contents are read again when the source is, and when the summaries
    /// under the titles appear.
    private struct ContentsKey: Hashable {
        var status: SourceStatus
        var summary: String?
    }

    private func identity(_ source: NotebookSource) -> some View {
        VStack(alignment: .leading, spacing: LAMSpace.cards) {
            HStack(spacing: 14) {
                NotebookSourceMark(format: source.format, side: 64)

                VStack(alignment: .leading, spacing: 4) {
                    Text(source.title)
                        .font(LAMFont.title)
                        .foregroundStyle(LAMColor.textPrimary)
                    Text(details(source))
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textSecondary)
                    if let url = source.url, let link = URL(string: url) {
                        Link(url, destination: link)
                            .font(LAMFont.note)
                            .foregroundStyle(LAMColor.link)
                            .lineLimit(1)
                    }
                }
            }

            if source.status == .ready {
                NavigationLink {
                    NotebookDocumentView(notebooks: notebooks, source: source, focus: nil)
                } label: {
                    Text("Открыть документ")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(LAMPrimaryButtonStyle())
            } else if let error = source.error {
                LAMBanner(role: .danger, message: error)
                Button("Повторить") { notebooks.retrySource(source) }
                    .buttonStyle(LAMSecondaryButtonStyle())
            }
        }
    }

    @ViewBuilder
    private func guide(_ source: NotebookSource) -> some View {
        if let summary = source.summary {
            VStack(alignment: .leading, spacing: 10) {
                Text(summary)
                    .font(LAMFont.row)
                    .lineSpacing(3)
                    .foregroundStyle(LAMColor.textPrimary)
                    .textSelection(.enabled)
                if !source.topics.isEmpty {
                    LAMFlow {
                        ForEach(source.topics, id: \.self) { LAMTag(text: $0) }
                    }
                }
                if let model = source.summaryModelID {
                    Text("Составлен моделью \(Self.modelName(model))")
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textTertiary)
                }
            }
            .lamCard()
        } else if notebooks.enrichingSourceIDs.contains(source.id) {
            AnswerStatusLine(text: String(localized: "Модель составляет конспект…"))
        } else {
            Button("Составить конспект") { notebooks.writeGuide(for: source) }
                .buttonStyle(LAMSecondaryButtonStyle())
        }
    }

    private func sectionRow(_ section: SourceSection, of source: NotebookSource) -> some View {
        NavigationLink {
            NotebookDocumentView(
                notebooks: notebooks, source: source, focus: .init(section: section))
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title)
                        .font(LAMFont.row)
                        .foregroundStyle(LAMColor.textPrimary)
                    if let summary = section.summary {
                        Text(summary)
                            .font(LAMFont.note)
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                }
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.leading, CGFloat(max(0, section.level - 1)) * 12)

                Spacer(minLength: 8)
                LAMDisclosureIndicator()
            }
            .settingsLinkLabel()
        }
        .buttonStyle(.lamRow)
    }

    private func details(_ source: NotebookSource) -> String {
        var parts = [source.format.title]
        if source.pageCount > 1 { parts.append(String(localized: "\(source.pageCount) стр.")) }
        parts.append(String(localized: "\(LAMFormat.decimal(source.tokenCount)) токенов"))
        if let language = source.language {
            parts.append(Locale.interface.localizedString(forLanguageCode: language) ?? language)
        }
        if source.ocrMode == .model { parts.append(String(localized: "распознано OvisOCR3")) }
        return parts.joined(separator: " · ")
    }

    static func modelName(_ id: String) -> String {
        ModelCatalog.variants.first { $0.id == id }?.title ?? id
    }
}
