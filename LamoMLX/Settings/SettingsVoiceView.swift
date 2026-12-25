import SwiftUI

/// Voice call settings: the language of the call and the models it needs.
struct SettingsVoiceView: View {
    @Binding var languageCode: String
    let library: ModelLibrary

    var body: some View {
        SettingsScreen(title: String(localized: "Голос")) {
            VStack(spacing: 0) {
                header
                SettingsGroup { languageRow }
                VoiceModelsSection(title: String(localized: "Модели"), library: library)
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

    private var header: some View {
        SettingsHeaderRow(
            title: String(localized: "Голосовой режим"),
            subtitle: "Nemotron 3.5 ASR · Supertonic 3"
        )
    }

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
            value: selectedLanguageTitle,
            selection: $languageCode
        ) {
            Text(String(localized: "Как в системе")).tag("")
            ForEach(VoiceLanguage.all) { language in
                Text(language.title).tag(language.code)
            }
        }
    }
}

#if DEBUG
    #Preview("Голос") {
        @Previewable @State var languageCode = "ru"
        NavigationStack {
            SettingsVoiceView(languageCode: $languageCode, library: .preview(downloaded: []))
        }
    }
#endif
