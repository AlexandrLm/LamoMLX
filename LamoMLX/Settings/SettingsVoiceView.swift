import SwiftUI

/// Voice call settings: who speaks and how, how the call listens, and the
/// models it needs.
struct SettingsVoiceView: View {
    @Binding var preferences: VoicePreferences
    let library: ModelLibrary

    @State private var previewer = VoicePreviewer()

    var body: some View {
        SettingsScreen(title: String(localized: "Голос")) {
            VStack(spacing: 0) {
                SettingsHeaderRow(
                    title: String(localized: "Голосовой режим"),
                    subtitle: "Nemotron 3.5 ASR · Supertonic 3")

                SettingsGroup {
                    languageRow
                    personaRow
                    speedRow
                }

                SettingsSectionLabel(title: String(localized: "Разговор"))
                SettingsGroup {
                    patienceRow
                    interruptsRow
                    savesCallsRow
                }

                VoiceModelsSection(title: String(localized: "Модели"), library: library)
            }
        }
        .onChange(of: preferences) { _, value in VoiceSettingsStore.save(value) }
        .onDisappear { previewer.close() }
    }

    // MARK: - Speech

    private var languageRow: some View {
        SettingsMenuRow(
            title: String(localized: "Язык общения"),
            help: SettingsHelp(
                title: String(localized: "Язык общения"),
                text: String(
                    localized:
                        "Распознавание речи, ответ модели и озвучка идут на этом языке. «Как в системе» берёт язык устройства."
                )
            ),
            value: VoiceSettingsStore.selectionTitle(for: preferences.language?.code),
            selection: $preferences.language
        ) {
            Text(String(localized: "Как в системе")).tag(VoiceLanguage?.none)
            ForEach(VoiceLanguage.all) { language in
                Text(language.title).tag(VoiceLanguage?.some(language))
            }
        }
    }

    private var personaRow: some View {
        HStack(spacing: 8) {
            SettingsMenuRow(
                title: String(localized: "Голос"),
                value: preferences.persona.title,
                selection: $preferences.persona
            ) {
                Section(String(localized: "Женские")) { personas(isFemale: true) }
                Section(String(localized: "Мужские")) { personas(isFemale: false) }
            }

            if previewer.isAvailable { sampleButton }
        }
        .onChange(of: preferences.persona) { previewer.stop() }
    }

    private func personas(isFemale: Bool) -> some View {
        ForEach(VoicePersona.allCases.filter { $0.isFemale == isFemale }) { persona in
            Text(persona.title).tag(persona)
        }
    }

    private var sampleButton: some View {
        let isPlaying = previewer.playing != nil
        return Button {
            previewer.toggle(preferences)
        } label: {
            Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                .font(LAMFont.icon(.small))
                .foregroundStyle(LAMColor.textPrimary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.lamIcon)
        .padding(.trailing, 6)
        .accessibilityLabel(
            isPlaying ? String(localized: "Остановить") : String(localized: "Послушать голос"))
    }

    private var speedRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SettingsRowLabel(title: String(localized: "Скорость речи"))
                Spacer(minLength: 8)
                Text(verbatim: speedText)
                    .font(LAMFont.data)
                    .foregroundStyle(LAMColor.textSecondary)
            }

            LAMDotSlider(
                value: $preferences.speed, range: VoicePreferences.speedRange, step: 0.05,
                marker: 1, label: String(localized: "Скорость речи"), valueText: speedText)
        }
        .padding(.horizontal, LAMSpace.card)
        .padding(.vertical, 12)
    }

    private var speedText: String {
        preferences.speed.formatted(.number.precision(.fractionLength(2))) + "×"
    }

    // MARK: - Conversation

    private var patienceRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsRowLabel(
                title: String(localized: "Ждать после паузы"),
                help: SettingsHelp(
                    title: String(localized: "Ждать после паузы"),
                    text: String(
                        localized:
                            "Сколько тишины считать концом фразы. После законченного вопроса ответ приходит быстрее, после оборванной фразы звонок ждёт дольше."
                    )))

            LAMSegments(
                items: VoiceEndpoint.Patience.allCases.map { .init(value: $0, title: $0.title) },
                selection: preferences.patience
            ) { preferences.patience = $0 }
        }
        .padding(.horizontal, LAMSpace.card)
        .padding(.vertical, 12)
    }

    private var interruptsRow: some View {
        SettingsToggleRow(
            title: String(localized: "Перебивать голосом"),
            isOn: $preferences.interruptsByVoice,
            help: SettingsHelp(
                title: String(localized: "Перебивать голосом"),
                text: String(
                    localized:
                        "Заговорите, и ответ остановится. После «угу» он продолжится с того же места. Если выключено, ответ останавливает только кнопка."
                )))
    }

    private var savesCallsRow: some View {
        SettingsToggleRow(
            title: String(localized: "Сохранять звонки в чаты"),
            isOn: $preferences.savesCalls,
            help: SettingsHelp(
                title: String(localized: "Сохранять звонки в чаты"),
                text: String(
                    localized:
                        "После звонка разговор появится в списке чатов, и его можно продолжить письменно. Сохраняется только текст, звук не записывается."
                )))
    }
}

extension VoiceEndpoint.Patience {
    fileprivate var title: String {
        switch self {
        case .quick: String(localized: "Меньше")
        case .normal: String(localized: "Обычно")
        case .patient: String(localized: "Дольше")
        }
    }
}

#if DEBUG
    #Preview("Голос") {
        @Previewable @State var preferences = VoicePreferences()
        NavigationStack {
            SettingsVoiceView(preferences: $preferences, library: .preview(downloaded: []))
        }
    }
#endif
