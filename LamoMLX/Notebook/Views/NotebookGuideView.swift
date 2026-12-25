import SwiftUI

/// The empty chat of a notebook: what to do next, summaries of the sources and
/// questions to begin with.
struct NotebookGuideView: View {
    @Bindable var notebooks: NotebookController
    let onShowSources: (() -> Void)?
    let onShowAudio: () -> Void
    let onAsk: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: LAMSpace.cards) {
            if notebooks.sources.isEmpty {
                EmptyStateCard(
                    icon: "books.vertical",
                    title: String(localized: "Добавьте источники"),
                    message: String(
                        localized:
                            "PDF, документы, страницы сайтов и заметки. Ответы опираются только на них и содержат ссылки на места в тексте."
                    )
                ) {
                    if let onShowSources {
                        Button("Открыть источники", action: onShowSources)
                            .buttonStyle(LAMPrimaryButtonStyle())
                    }
                }
            } else {
                if !notebooks.chat.isReady {
                    modelHint
                }
                if !notebooks.readySelectedSources.isEmpty {
                    audioOverview
                }
                ForEach(guides) { source in
                    sourceGuide(source)
                }
                if notebooks.readySelectedSources.isEmpty, notebooks.isProcessingSources {
                    AnswerStatusLine(
                        text: String(
                            localized:
                                "Источники обрабатываются. Можно будет спросить, как только первый будет готов."
                        ))
                }
                if !notebooks.suggestedQuestions.isEmpty {
                    suggestions
                }
            }
        }
    }

    private var guides: [NotebookSource] {
        notebooks.readySelectedSources.filter { $0.summary != nil }.prefix(4).map { $0 }
    }

    private var audioOverview: some View {
        Button(action: onShowAudio) {
            HStack(spacing: 12) {
                LAMIconTile(systemName: "waveform", tint: LAMColor.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Аудиообзор")
                        .font(LAMFont.rowTitle)
                        .foregroundStyle(LAMColor.textPrimary)
                    Text(audioDetail)
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                LAMDisclosureIndicator()
            }
            .lamCard()
        }
        .buttonStyle(.lamCard)
        .accessibilityElement(children: .combine)
    }

    private var audioDetail: String {
        if notebooks.audio.workingNotebookID == notebooks.currentID {
            return String(localized: "Записывается…")
        }
        if let overview = notebooks.audio.overview {
            let length = Duration.seconds(overview.duration.rounded())
                .formatted(.time(pattern: .minuteSecond))
            return String(localized: "Готов, \(length)")
        }
        return String(localized: "Два голоса расскажут о главном в источниках")
    }

    private var modelHint: some View {
        LAMBanner(
            role: .info,
            message: String(
                localized:
                    "Модель загрузится при первом вопросе: блокнот использует модель, выбранную в чате."
            ),
            icon: "cpu",
            style: .inline)
    }

    private func sourceGuide(_ source: NotebookSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(source.title, systemImage: source.kind.symbolName)
                .font(LAMFont.rowTitle)
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(2)
            if let summary = source.summary {
                Text(summary)
                    .font(LAMFont.row)
                    .foregroundStyle(LAMColor.textPrimary)
                    .textSelection(.enabled)
            }
            if !source.topics.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(source.topics, id: \.self) { topic in
                            Button(topic) {
                                onAsk(String(localized: "Что источники говорят о теме «\(topic)»?"))
                            }
                            .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                            .disabled(!notebooks.canAsk)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .lamCard()
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardSectionLabel(title: String(localized: "Можно спросить"))
                .padding(.top, 12)
            ForEach(notebooks.suggestedQuestions, id: \.self) { question in
                Button {
                    onAsk(question)
                } label: {
                    HStack {
                        Text(question)
                            .font(LAMFont.row)
                            .foregroundStyle(LAMColor.textPrimary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .font(LAMFont.icon(.regular, .semibold))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .lamPanel(fill: LAMColor.surface)
                }
                .buttonStyle(.lamCard)
                .disabled(!notebooks.canAsk)
            }
        }
    }
}
