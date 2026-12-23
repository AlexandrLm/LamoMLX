import SwiftUI

/// The empty chat of a notebook: what to do next, summaries of the sources and
/// questions to begin with.
struct NotebookGuideView: View {
    @Bindable var notebooks: NotebookController
    let onShowSources: (() -> Void)?
    let onShowAudio: () -> Void
    let onAsk: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if notebooks.sources.isEmpty {
                EmptyStateCard(
                    icon: "books.vertical",
                    title: String(localized: "Добавьте источники"),
                    message: String(
                        localized:
                            "PDF, документы, страницы сайтов и заметки. Ответы опираются только на них и содержат ссылки на места в тексте."
                    ))
                if let onShowSources {
                    Button("Открыть источники", systemImage: "books.vertical", action: onShowSources)
                        .buttonStyle(.borderedProminent)
                        .tint(LAMColor.accent)
                        .frame(maxWidth: .infinity)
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
                    HStack(spacing: 9) {
                        LAMActivityDots(active: true)
                        Text("Источники обрабатываются. Можно будет спросить, как только первый будет готов.")
                            .font(LAMFont.label(13))
                            .foregroundStyle(LAMColor.textSecondary)
                    }
                }
                if !notebooks.suggestedQuestions.isEmpty {
                    suggestions
                }
            }
        }
        .padding(.top, 12)
    }

    private var guides: [NotebookSource] {
        notebooks.readySelectedSources.filter { $0.summary != nil }.prefix(4).map { $0 }
    }

    private var audioOverview: some View {
        Button(action: onShowAudio) {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.title3)
                    .foregroundStyle(LAMColor.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Аудиообзор")
                        .font(LAMFont.label(14))
                        .foregroundStyle(LAMColor.textPrimary)
                    Text(audioDetail)
                        .font(LAMFont.label(12))
                        .foregroundStyle(LAMColor.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
                    .fill(LAMColor.surface))
            .contentShape(Rectangle())
        }
        .buttonStyle(LAMPressableStyle(shape: .rounded(LAMRadius.card)))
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
        Label(
            "Модель загрузится при первом вопросе: блокнот использует модель, выбранную в чате.",
            systemImage: "cpu"
        )
        .font(LAMFont.label(13))
        .foregroundStyle(LAMColor.textSecondary)
    }

    private func sourceGuide(_ source: NotebookSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(source.title, systemImage: source.kind.symbolName)
                .font(LAMFont.label(14))
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(2)
            if let summary = source.summary {
                Text(summary)
                    .font(LAMFont.body(15))
                    .foregroundStyle(LAMColor.textPrimary)
                    .textSelection(.enabled)
            }
            if !source.topics.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(source.topics, id: \.self) { topic in
                            Button {
                                onAsk(String(localized: "Что источники говорят о теме «\(topic)»?"))
                            } label: {
                                Text(topic)
                                    .font(LAMFont.label(12))
                                    .foregroundStyle(LAMColor.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(LAMColor.surfaceMuted))
                            }
                            .buttonStyle(.plain)
                            .disabled(!notebooks.canAsk)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
                .fill(LAMColor.surface))
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Можно спросить")
                .font(LAMFont.micro(10))
                .tracking(1)
                .textCase(.uppercase)
                .foregroundStyle(LAMColor.textTertiary)
            ForEach(notebooks.suggestedQuestions, id: \.self) { question in
                Button {
                    onAsk(question)
                } label: {
                    HStack {
                        Text(question)
                            .font(LAMFont.body(15))
                            .foregroundStyle(LAMColor.textPrimary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                            .strokeBorder(LAMColor.border, lineWidth: 0.75))
                    .contentShape(Rectangle())
                }
                .buttonStyle(LAMPressableStyle(shape: .rounded(LAMRadius.control)))
                .disabled(!notebooks.canAsk)
            }
        }
    }
}
