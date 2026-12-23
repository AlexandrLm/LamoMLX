import SwiftUI

/// The audio overview: how to make one, its progress, and the player with a
/// transcript that follows the voice.
struct NotebookAudioView: View {
    @Bindable var notebooks: NotebookController
    @State private var confirmsReplacement = false

    private var audio: AudioOverviewController { notebooks.audio }

    private var isWorkingHere: Bool {
        audio.workingNotebookID != nil && audio.workingNotebookID == notebooks.currentID
    }

    private var failure: String? {
        guard let failure = audio.failure, failure.notebookID == notebooks.currentID else {
            return nil
        }
        return failure.message
    }

    var body: some View {
        NavigationStack {
            Group {
                if isWorkingHere, let stage = audio.stage {
                    AudioOverviewProgress(stage: stage) { audio.cancel() }
                } else if let overview = audio.overview {
                    AudioOverviewTranscript(overview: overview, player: audio.player)
                } else {
                    invitation
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LAMColor.background)
            .navigationTitle("Аудиообзор")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheetCloseToolbar()
            .toolbar { menu }
            .confirmationDialog(
                "Записать обзор заново?", isPresented: $confirmsReplacement,
                titleVisibility: .visible
            ) {
                Button("Записать заново") { make() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Нынешняя запись останется, пока новая не будет готова.")
            }
        }
    }

    private func make() {
        audio.make(from: notebooks.readySelectedSources)
    }

    @ToolbarContentBuilder
    private var menu: some ToolbarContent {
        if audio.overview != nil, !isWorkingHere {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if let url = audio.audioURL {
                        ShareLink(item: url)
                    }
                    Button("Записать заново", systemImage: "arrow.clockwise") {
                        confirmsReplacement = true
                    }
                    .disabled(notebooks.readySelectedSources.isEmpty || audio.isWorking)
                    Button("Удалить", systemImage: "trash", role: .destructive) { audio.delete() }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(String(localized: "Действия с аудиообзором"))
            }
        }
    }

    private var invitation: some View {
        ScrollView {
            VStack(spacing: 18) {
                EmptyStateCard(
                    icon: "waveform",
                    title: String(localized: "Послушайте источники"),
                    message: String(
                        localized:
                            "Два голоса расскажут о главном в отмеченных источниках за несколько минут. Текст пишет выбранная модель, запись остаётся на устройстве."
                    ))
                if let failure {
                    Text(failure)
                        .font(LAMFont.label(13))
                        .foregroundStyle(LAMColor.danger)
                        .multilineTextAlignment(.center)
                }
                Button("Записать обзор", systemImage: "waveform") { make() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(LAMColor.accent)
                    .disabled(notebooks.readySelectedSources.isEmpty || audio.isWorking)
                Text(note)
                    .font(LAMFont.label(12))
                    .foregroundStyle(LAMColor.textTertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(20)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }

    private var note: String {
        if notebooks.readySelectedSources.isEmpty {
            return String(localized: "Отметьте хотя бы один готовый источник.")
        }
        if audio.isWorking {
            return String(localized: "Сейчас записывается обзор другого блокнота.")
        }
        if !VoiceTTSAssets.hasAssets {
            let size = VoiceModel.synthesis.approximateBytes.formatted(.byteCount(style: .file))
            return String(
                localized: "Один раз скачается голос Supertonic 3, \(size). Не сворачивайте приложение, пока идёт запись.")
        }
        return String(localized: "Не сворачивайте приложение, пока идёт запись.")
    }
}

private struct AudioOverviewProgress: View {
    let stage: AudioOverviewController.Stage
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            LAMActivityDots(active: true)
            Text(title)
                .font(.headline)
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
            ProgressView(value: fraction)
                .tint(LAMColor.accent)
                .frame(maxWidth: 280)
            Text("Не сворачивайте приложение, пока идёт запись.")
                .font(LAMFont.label(12))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
            Button("Отменить", role: .cancel, action: onCancel)
                .buttonStyle(.bordered)
        }
        .padding(24)
        .accessibilityElement(children: .contain)
    }

    private var title: String {
        switch stage {
        case .voice: String(localized: "Загрузка голоса…")
        case .model: String(localized: "Загружаю модель…")
        case .writing(let done, let total):
            String(localized: "Пишу сценарий: часть \(min(done + 1, total)) из \(total)")
        case .recording: String(localized: "Записываю голоса…")
        }
    }

    private var fraction: Double? {
        switch stage {
        case .voice(let fraction): fraction.map { min(max($0, 0), 1) }
        case .model: nil
        case .writing(let done, let total): total > 0 ? Double(done) / Double(total) : nil
        case .recording(let fraction): fraction
        }
    }
}

private struct AudioOverviewTranscript: View {
    let overview: AudioOverview
    @Bindable var player: AudioOverviewPlayer
    @State private var scrubbing: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var currentID: Int? {
        player.position > 0 || player.isPlaying
            ? overview.line(at: scrubbing ?? player.position)?.id : nil
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(overview.lines) { line in
                        row(line)
                    }
                    Text("Сценарий написала модель. Важное сверяйте с источниками.")
                        .font(LAMFont.label(12))
                        .foregroundStyle(LAMColor.textTertiary)
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                }
                .padding(16)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: currentID) { _, id in
                guard let id, player.isPlaying else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { controls }
    }

    private func row(_ line: AudioOverview.Line) -> some View {
        let isCurrent = line.id == currentID
        return Button {
            player.seek(to: line.start)
            player.play()
        } label: {
            Text(line.text)
                .font(line.speaker == .host ? .body.weight(.semibold) : .body)
                .foregroundStyle(
                    isCurrent || currentID == nil ? LAMColor.textPrimary : LAMColor.textSecondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                        .fill(isCurrent ? LAMColor.surfaceMuted : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(line.id)
        .accessibilityHint(String(localized: "Слушать с этого места"))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Slider(
                value: Binding(
                    get: { scrubbing ?? player.position },
                    set: { scrubbing = $0 }),
                in: 0...max(player.duration, 1)
            ) { editing in
                if !editing, let time = scrubbing {
                    player.seek(to: time)
                    scrubbing = nil
                }
            }
            .tint(LAMColor.accent)
            .accessibilityLabel(String(localized: "Место в записи"))
            .accessibilityValue(time(scrubbing ?? player.position))

            HStack {
                Text(time(scrubbing ?? player.position))
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 26) {
                    Button("Назад на 15 секунд", systemImage: "gobackward.15") {
                        player.skip(-AudioOverviewPlayer.skipInterval)
                    }
                    Button(
                        player.isPlaying ? "Пауза" : "Слушать",
                        systemImage: player.isPlaying ? "pause.fill" : "play.fill"
                    ) { player.toggle() }
                    .font(.title)
                    .frame(minWidth: 44, minHeight: 44)
                    .keyboardShortcut(.space, modifiers: [])
                    Button("Вперёд на 15 секунд", systemImage: "goforward.15") {
                        player.skip(AudioOverviewPlayer.skipInterval)
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.title2)
                .foregroundStyle(LAMColor.textPrimary)
                Menu {
                    Picker("Скорость", selection: $player.rate) {
                        ForEach(AudioOverviewPlayer.rates, id: \.self) { rate in
                            Text(label(rate)).tag(rate)
                        }
                    }
                } label: {
                    Text(label(player.rate))
                }
                .fixedSize()
                .accessibilityLabel(String(localized: "Скорость"))
                .accessibilityValue(label(player.rate))
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(LAMColor.textSecondary)
        }
        .padding(16)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func time(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond))
    }

    private func label(_ rate: Float) -> String {
        "\(rate.formatted(.number.precision(.fractionLength(0...2))))×"
    }
}
