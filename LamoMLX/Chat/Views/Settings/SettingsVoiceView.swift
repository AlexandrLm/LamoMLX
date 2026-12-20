import SwiftUI

/// Voice call settings: the language the call listens, answers and speaks
/// in, the Nemotron speech recognition model and the Supertonic 3 voice
/// model that both download on first use.
struct SettingsVoiceView: View {
    @Binding var languageCode: String

    var body: some View {
        SettingsScreen(title: String(localized: "Голос")) {
            VStack(spacing: 10) {
                hero
                languageCard
                recognitionCard
                voiceCard
            }
        }
        .onChange(of: languageCode) { _, newValue in
            VoiceSettingsStore.setLanguageCode(newValue.isEmpty ? nil : newValue)
        }
    }

    private var selectedLanguageTitle: String {
        VoiceSettingsStore.selectionTitle(
            for: languageCode.isEmpty ? nil : languageCode)
    }

    // MARK: - Hero

    private var hero: some View {
        SettingsHeroCard(
            icon: "waveform",
            title: String(localized: "Голосовой режим"),
            summary: String(
                localized:
                    "Приложение слушает вас, отвечает и озвучивает ответ на выбранном языке."
            ),
            status: SettingsHeroStatus(
                label: selectedLanguageTitle,
                tint: LAMColor.textPrimary,
                isActive: true
            )
        ) {
            LAMTag(text: "Supertonic 3")
                .fixedSize()
            LAMTag(text: String(localized: "31 язык"))
                .fixedSize()
        }
    }

    // MARK: - Language

    private var languageCard: some View {
        SettingsCard(
            title: String(localized: "Язык общения"),
            icon: "globe",
            spacing: 8,
            verticalPadding: 12
        ) {
            SettingsPickerRow(
                title: String(localized: "Язык"),
                icon: "character.bubble",
                selection: $languageCode
            ) {
                Text(String(localized: "Как в системе")).tag("")
                ForEach(VoiceLanguage.all) { language in
                    Text(language.title).tag(language.code)
                }
            }

            Text(
                String(
                    localized:
                        "Распознавание речи, ответ модели и озвучка идут на этом языке. «Как в системе» берёт язык устройства."
                )
            )
            .font(LAMFont.mono(9.5))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Speech recognition

    private var recognitionCard: some View {
        SettingsCard(
            title: String(localized: "Распознавание речи"),
            icon: "mic",
            spacing: 10,
            verticalPadding: 12
        ) {
            HStack(spacing: 8) {
                Text(verbatim: "Nemotron 3.5 ASR")
                    .font(.system(.subheadline, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Spacer(minLength: 8)

                Text(recognitionStatusTitle)
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(
                        VoiceASRAssets.hasAssets ? LAMColor.textSecondary : LAMColor.textTertiary
                    )
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(
                    String(
                        localized:
                            "Модель занимает ≈ \(ByteSizeFormatter.label(Int(VoiceASRAssets.totalBytes))) и после загрузки работает офлайн."
                    )
                )
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

                Text(
                    String(
                        localized:
                            "NVIDIA Nemotron 3.5 ASR Streaming Multilingual 0.6B. Запуск — FluidAudio (Apache 2.0)."
                    )
                )
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var recognitionStatusTitle: String {
        if VoiceASRAssets.hasAssets {
            return String(localized: "Скачан")
        }
        return String(localized: "Скачается при первом звонке")
    }

    // MARK: - Speech synthesis

    private var voiceCard: some View {
        SettingsCard(
            title: String(localized: "Синтез речи"),
            icon: "speaker.wave.2",
            spacing: 10,
            verticalPadding: 12
        ) {
            HStack(spacing: 8) {
                Text(verbatim: "Supertonic 3")
                    .font(.system(.subheadline, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Spacer(minLength: 8)

                Text(voiceStatusTitle)
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(
                        VoiceTTSAssets.hasAssets ? LAMColor.textSecondary : LAMColor.textTertiary
                    )
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(
                    String(
                        localized:
                            "Модель занимает ≈ \(ByteSizeFormatter.label(Int(VoiceTTSAssets.totalBytes))) и после загрузки работает офлайн."
                    )
                )
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

                Text(
                    String(
                        localized:
                            "Supertonic 3 от Supertone. Веса под лицензией OpenRAIL-M, синтез — FluidAudio (Apache 2.0)."
                    )
                )
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var voiceStatusTitle: String {
        if VoiceTTSAssets.hasAssets {
            return String(localized: "Скачан")
        }
        return String(localized: "Скачается при первом звонке")
    }
}

#if DEBUG
    #Preview("Голос") {
        @Previewable @State var languageCode = "ru"
        NavigationStack {
            SettingsVoiceView(languageCode: $languageCode)
        }
    }
#endif
