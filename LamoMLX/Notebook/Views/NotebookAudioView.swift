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
                    AudioOverviewTranscript(
                        title: notebooks.current?.title ?? "", overview: overview,
                        player: audio.player)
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
            VStack(alignment: .leading, spacing: LAMSpace.section) {
                LAMDotWaveform(levels: LAMDotWaveform.sample, dotSize: 3.6, spacing: 2.6)
                    .frame(height: 140)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Послушайте источники")
                        .font(LAMFont.title)
                        .foregroundStyle(LAMColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(
                        "Два голоса расскажут о главном в отмеченных источниках за несколько минут. Текст пишет выбранная модель, запись остаётся на устройстве."
                    )
                    .font(LAMFont.body)
                    .lineSpacing(3)
                    .foregroundStyle(LAMColor.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)

                if let failure {
                    LAMBanner(role: .danger, message: failure)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        make()
                    } label: {
                        Text("Записать обзор").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LAMPrimaryButtonStyle(size: .large))
                    .disabled(notebooks.readySelectedSources.isEmpty || audio.isWorking)

                    Text(note)
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(LAMSpace.transcript)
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
            let size = ByteSizeFormatter.approximate(VoiceModel.synthesis.approximateBytes)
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
        VStack(alignment: .leading, spacing: LAMSpace.section) {
            // The recording takes shape: the picture fills as the work goes on.
            LAMDotWaveform(
                levels: LAMDotWaveform.sample, progress: fraction ?? 0, dotSize: 3.6, spacing: 2.6)
                .frame(height: 140)
                .lamAnimation(LAMMotion.fade, value: fraction)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(title)
                        .font(LAMFont.title)
                        .foregroundStyle(LAMColor.textPrimary)
                    LAMActivityDots(active: true)
                }
                Text("Не сворачивайте приложение, пока идёт запись.")
                    .font(LAMFont.body)
                    .foregroundStyle(LAMColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(
                fraction.map { LAMFormat.percent($0) } ?? "")

            Button("Отменить", role: .cancel, action: onCancel)
                .buttonStyle(LAMSecondaryButtonStyle())
            Spacer(minLength: 0)
        }
        .padding(LAMSpace.transcript)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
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
    let title: String
    let overview: AudioOverview
    @Bindable var player: AudioOverviewPlayer
    @State private var scrubbing: Double?

    private var currentID: Int? {
        player.position > 0 || player.isPlaying
            ? overview.line(at: scrubbing ?? player.position)?.id : nil
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    VStack(alignment: .leading, spacing: 10) {
                        NotebookTitle(text: title)
                        Text(LAMFormat.dayMonth(overview.createdAt))
                            .font(LAMFont.note)
                            .foregroundStyle(LAMColor.textSecondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 16)

                    ForEach(overview.lines) { line in
                        row(line)
                    }
                    Text("Сценарий написала модель. Важное сверяйте с источниками.")
                        .font(LAMFont.note)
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
                withLAMAnimation(LAMMotion.fade) {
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
                .font(line.speaker == .host ? LAMFont.body.weight(.semibold) : LAMFont.body)
                .lineSpacing(3)
                .foregroundStyle(
                    isCurrent || currentID == nil ? LAMColor.textPrimary : LAMColor.textSecondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                        .fill(isCurrent ? LAMColor.surface : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(line.id)
        .accessibilityHint(String(localized: "Слушать с этого места"))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var controls: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                LAMDotWaveform(
                    levels: overview.levels ?? [], progress: shown / max(player.duration, 1),
                    dotSize: 3, spacing: 2.2,
                    onSeek: { scrubbing = $0 * player.duration },
                    // The sound jumps once, when the finger is lifted.
                    onSeekEnded: seek)
                .frame(height: 56)
                .sensoryFeedback(.selection, trigger: scrubbing == nil)

                HStack {
                    Text(LAMFormat.clock(shown))
                    Spacer()
                    Text(LAMFormat.clock(player.duration))
                }
                .font(LAMFont.data)
                .foregroundStyle(LAMColor.textSecondary)
            }
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Место в записи"))
            .accessibilityValue(LAMFormat.clock(shown))
            .accessibilityAdjustableAction { direction in
                let step = AudioOverviewPlayer.skipInterval
                player.skip(direction == .increment ? step : -step)
            }

            HStack(spacing: 28) {
                Button("Назад на 15 секунд", systemImage: "gobackward.15") {
                    player.skip(-AudioOverviewPlayer.skipInterval)
                }
                Button(
                    player.isPlaying ? "Пауза" : "Слушать",
                    systemImage: player.isPlaying ? "pause.fill" : "play.fill"
                ) { player.toggle() }
                .foregroundStyle(LAMColor.onSignal)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 60, height: 60)
                .background(LAMColor.signal, in: Circle())
                .keyboardShortcut(.space, modifiers: [])
                Button("Вперёд на 15 секунд", systemImage: "goforward.15") {
                    player.skip(AudioOverviewPlayer.skipInterval)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.lamIcon)
            .font(LAMFont.icon(.hero, .medium))
            .foregroundStyle(LAMColor.textPrimary)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) { speed }
        }
        .padding(.horizontal, LAMSpace.transcript)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .background(LAMColor.background)
        .overlay(alignment: .top) { LAMDivider() }
    }

    private var speed: some View {
        Menu {
            Picker("Скорость", selection: $player.rate) {
                ForEach(AudioOverviewPlayer.rates, id: \.self) { rate in
                    Text(label(rate)).tag(rate)
                }
            }
        } label: {
            Text(label(player.rate))
                .font(LAMFont.data)
                .foregroundStyle(LAMColor.textPrimary)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 32)
                .lamSurface(Capsule(), fill: LAMColor.surface)
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(String(localized: "Скорость"))
        .accessibilityValue(label(player.rate))
    }

    /// Where the finger is, or where the voice is.
    private var shown: Double { scrubbing ?? player.position }

    private func seek() {
        guard let time = scrubbing else { return }
        player.seek(to: time)
        scrubbing = nil
    }

    private func label(_ rate: Float) -> String {
        "\(rate.formatted(.number.precision(.fractionLength(0...2)).locale(.interface)))×"
    }
}
