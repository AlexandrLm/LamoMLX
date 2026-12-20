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
                modelsCard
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
            LAMTag(text: "Nemotron 3.5 ASR")
                .fixedSize()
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

    // MARK: - Models

    private var modelsCard: some View {
        SettingsCard(
            title: String(localized: "Модели"),
            icon: "cpu",
            spacing: 12,
            verticalPadding: 14
        ) {
            VStack(alignment: .leading, spacing: 12) {
                VoiceModelRow(
                    icon: "mic.fill",
                    title: "Nemotron 3.5 ASR",
                    role: String(localized: "Распознавание речи"),
                    size: "≈ " + ByteSizeFormatter.label(Int(VoiceASRAssets.totalBytes)),
                    isDownloaded: VoiceASRAssets.hasAssets
                )

                LAMDivider()

                VoiceModelRow(
                    icon: "speaker.wave.2.fill",
                    title: "Supertonic 3",
                    role: String(localized: "Синтез речи"),
                    size: "≈ " + ByteSizeFormatter.label(Int(VoiceTTSAssets.totalBytes)),
                    isDownloaded: VoiceTTSAssets.hasAssets
                )

                LAMDivider()

                VStack(alignment: .leading, spacing: 5) {
                    Text(
                        String(
                            localized:
                                "Обе модели скачиваются при первом звонке и после этого работают офлайн."
                        )
                    )
                    Text(
                        String(
                            localized:
                                "NVIDIA Nemotron 3.5 ASR Streaming Multilingual 0.6B. Запуск — FluidAudio (Apache 2.0)."
                        )
                    )
                    Text(
                        String(
                            localized:
                                "Supertonic 3 от Supertone. Веса под лицензией OpenRAIL-M, синтез — FluidAudio (Apache 2.0)."
                        )
                    )
                }
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One voice model inside the models card: purpose, size and download state.
private struct VoiceModelRow: View {
    let icon: String
    let title: String
    let role: String
    let size: String
    let isDownloaded: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            LAMIconTile(systemName: icon, side: 34)

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title)
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 5) {
                    Text(role)
                        .font(.system(.footnote))
                        .foregroundStyle(LAMColor.textSecondary)

                    Text(verbatim: "·")
                        .font(.system(.footnote))
                        .foregroundStyle(LAMColor.textTertiary)

                    Text(verbatim: size)
                        .font(LAMFont.mono(9.5))
                        .foregroundStyle(LAMColor.textTertiary)
                        .monospacedDigit()
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)

                statusBadge
                    .padding(.top, 2)
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var statusBadge: some View {
        LAMBadge(
            text: isDownloaded
                ? String(localized: "Скачан")
                : String(localized: "Скачается при первом звонке"),
            tint: isDownloaded ? LAMColor.textPrimary : LAMColor.textTertiary,
            fill: isDownloaded ? .tinted(LAMColor.accent) : .solid(LAMColor.surfaceMuted),
            borderTint: isDownloaded ? LAMColor.accent.opacity(0.30) : LAMColor.border,
            leading: .dot(isDownloaded ? LAMColor.accent : LAMColor.textTertiary),
            size: .compact
        )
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
