import SwiftUI

/// What an empty chat of a notebook offers: ways to add the first documents,
/// or an overview to listen to, summaries and questions to begin with.
struct NotebookGuideView: View {
    @Bindable var notebooks: NotebookController
    let onImport: (NotebookImportKind) -> Void
    let onOpenSource: (NotebookSource) -> Void
    let onShowAudio: () -> Void
    let onAsk: (String) -> Void

    var body: some View {
        if notebooks.sources.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Text(
                    "Добавьте документы, и блокнот будет отвечать только по ним, со ссылками на места в тексте."
                )
                .font(LAMFont.body)
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                NotebookImportGrid(onChoose: onImport)
            }
        } else {
            VStack(alignment: .leading, spacing: LAMSpace.section) {
                if notebooks.readySelectedSources.isEmpty, notebooks.isProcessingSources {
                    AnswerStatusLine(
                        text: String(
                            localized:
                                "Источники обрабатываются. Можно будет спросить, как только первый будет готов."
                        ))
                }
                if !notebooks.readySelectedSources.isEmpty {
                    NotebookAudioCard(
                        audio: notebooks.audio, notebookID: notebooks.currentID, onOpen: onShowAudio)
                }
                if !guides.isEmpty { summaries }
                if !notebooks.suggestedQuestions.isEmpty { suggestions }
                if !notebooks.chat.isReady { modelHint }
            }
        }
    }

    private var guides: [NotebookSource] {
        notebooks.readySelectedSources.filter { $0.summary != nil }.prefix(4).map { $0 }
    }

    private var modelHint: some View {
        Text("Модель загрузится при первом вопросе: блокнот использует модель, выбранную в чате.")
            .font(LAMFont.note)
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Summaries

    private var summaries: some View {
        VStack(alignment: .leading, spacing: LAMSpace.cards) {
            CardSectionLabel(title: String(localized: "Коротко о главном"))
            ForEach(guides) { source in
                sourceGuide(source)
            }
        }
    }

    private func sourceGuide(_ source: NotebookSource) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                onOpenSource(source)
            } label: {
                HStack(spacing: 10) {
                    NotebookSourceMark(format: source.format, side: 32)
                    Text(source.title)
                        .font(LAMFont.rowTitle)
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    LAMDisclosureIndicator()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.lamText)

            if let summary = source.summary {
                Text(summary)
                    .font(LAMFont.row)
                    .lineSpacing(3)
                    .foregroundStyle(LAMColor.textPrimary)
                    .textSelection(.enabled)
            }
            if !source.topics.isEmpty {
                NotebookTopics(topics: source.topics, isEnabled: notebooks.canAsk, onAsk: onAsk)
            }
        }
        .lamCard()
    }

    // MARK: - Questions

    private var suggestions: some View {
        let questions = notebooks.suggestedQuestions
        return VStack(alignment: .leading, spacing: LAMSpace.cards) {
            CardSectionLabel(title: String(localized: "Можно спросить"))
            VStack(spacing: 0) {
                ForEach(questions.indices, id: \.self) { index in
                    Button {
                        onAsk(questions[index])
                    } label: {
                        HStack(spacing: 12) {
                            Text(questions[index])
                                .font(LAMFont.row)
                                .foregroundStyle(LAMColor.textPrimary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up")
                                .font(LAMFont.icon(.regular, .semibold))
                                .foregroundStyle(LAMColor.textTertiary)
                                .accessibilityHidden(true)
                        }
                        .settingsLinkLabel()
                    }
                    .buttonStyle(.lamRow)
                    .settingsGroupRow(isFirst: index == 0, isLast: index == questions.count - 1)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
                    .strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline)
            }
            .disabled(!notebooks.canAsk)
        }
    }
}

/// Themes of a source. A tap asks what the sources say about one.
struct NotebookTopics: View {
    let topics: [String]
    let isEnabled: Bool
    let onAsk: (String) -> Void

    var body: some View {
        LAMFlow {
            ForEach(topics, id: \.self) { topic in
                Button(topic) {
                    onAsk(String(localized: "Что источники говорят о теме «\(topic)»?"))
                }
                .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                .disabled(!isEnabled)
            }
        }
    }
}

// MARK: - Audio

/// The recorded overview as a picture of its sound. The round button plays it
/// here; the rest of the card opens the player.
private struct NotebookAudioCard: View {
    let audio: AudioOverviewController
    let notebookID: UUID?
    let onOpen: () -> Void

    private var isWorking: Bool { audio.workingNotebookID != nil && audio.workingNotebookID == notebookID }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    icon
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Аудиообзор")
                            .font(LAMFont.rowTitle)
                            .foregroundStyle(LAMColor.textPrimary)
                        Text(detail)
                            .font(LAMFont.note)
                            .foregroundStyle(LAMColor.textSecondary)
                            .monospacedDigit()
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    LAMDisclosureIndicator()
                }
                if audio.overview != nil || isWorking {
                    LAMDotWaveform(
                        levels: audio.overview?.levels ?? LAMDotWaveform.sample, progress: progress)
                        .frame(height: 36)
                }
            }
            .lamCard()
        }
        .buttonStyle(.lamCard)
        .accessibilityElement(children: .combine)
        .overlay(alignment: .topLeading) {
            if audio.overview != nil, !isWorking {
                playButton.padding(LAMSpace.card)
            }
        }
    }

    @ViewBuilder
    private var icon: some View {
        if audio.overview != nil, !isWorking {
            // The play button lies here: a button cannot hold another one.
            Color.clear.frame(width: 40, height: 40)
        } else {
            LAMIconTile(systemName: "waveform", side: 40)
        }
    }

    private var playButton: some View {
        Button {
            audio.player.toggle()
        } label: {
            Image(systemName: audio.player.isPlaying ? "pause.fill" : "play.fill")
                .font(LAMFont.icon(.medium, .bold))
                .foregroundStyle(LAMColor.onSignal)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 40)
                .background(LAMColor.signal, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.lamIcon)
        .accessibilityLabel(
            audio.player.isPlaying ? String(localized: "Пауза") : String(localized: "Слушать"))
    }

    private var progress: Double {
        if isWorking {
            if case .recording(let fraction)? = audio.stage { return fraction }
            return 0
        }
        guard audio.player.duration > 0 else { return 0 }
        return audio.player.position / audio.player.duration
    }

    private var detail: String {
        if isWorking { return String(localized: "Записывается…") }
        guard let overview = audio.overview else {
            return String(localized: "Два голоса расскажут о главном в источниках")
        }
        let length = LAMFormat.clock(overview.duration)
        guard audio.player.position > 0 else { return length }
        return "\(LAMFormat.clock(audio.player.position)) / \(length)"
    }
}
