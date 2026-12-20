import SwiftUI

/// Voice call settings in the generation screen's style: a flat list on the
/// page background, hairlines instead of cards, monospaced values and
/// explanations behind the labels.
struct SettingsVoiceView: View {
    @Binding var languageCode: String

    var body: some View {
        SettingsScreen(title: String(localized: "Голос")) {
            VStack(spacing: 0) {
                header
                languageRow
                modelsSection

                Text(String(localized: "Скачиваются при первом звонке и работают офлайн"))
                    .font(LAMFont.mono(11))
                    .foregroundStyle(LAMColor.textTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
                    .padding(.top, 20)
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

    // MARK: - Header

    /// Screen identity and the current language, as one flat row with the
    /// same status dot and monospaced title as the generation screen.
    private var header: some View {
        GenerationRow {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "Голосовой режим"))
                        .font(.system(.headline, design: .monospaced, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(verbatim: "Nemotron 3.5 ASR · Supertonic 3")
                        .font(LAMFont.mono(11))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Circle()
                        .fill(LAMColor.accent)
                        .frame(width: 7, height: 7)

                    GenerationLabel(title: selectedLanguageTitle, isSecondary: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    Text(verbatim: "\(String(localized: "Язык общения")): \(selectedLanguageTitle)"))
            }
        }
    }

    // MARK: - Language

    private var languageRow: some View {
        GenerationRow {
            HStack(spacing: 12) {
                GenerationLabel(
                    title: String(localized: "Язык общения"),
                    help: SettingsHelp(
                        title: String(localized: "Язык общения"),
                        text: String(
                            localized:
                                "Распознавание речи, ответ модели и озвучка идут на этом языке. «Как в системе» берёт язык устройства."
                        )
                    )
                )

                Spacer(minLength: 8)

                Menu {
                    Picker(String(localized: "Язык"), selection: $languageCode) {
                        Text(String(localized: "Как в системе")).tag("")
                        ForEach(VoiceLanguage.all) { language in
                            Text(language.title).tag(language.code)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(selectedLanguageTitle)
                            .font(.system(.callout, design: .monospaced, weight: .medium))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .menuStyle(.button)
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel(String(localized: "Язык общения"))
                .accessibilityValue(selectedLanguageTitle)
            }
        }
    }

    // MARK: - Models

    private var modelsSection: some View {
        VStack(spacing: 0) {
            GenerationSectionLabel(title: String(localized: "Модели"))

            modelRow(
                title: "Nemotron 3.5 ASR",
                role: String(localized: "Распознавание речи"),
                size: "≈ " + ByteSizeFormatter.label(Int(VoiceASRAssets.totalBytes)),
                isDownloaded: VoiceASRAssets.hasAssets,
                help: SettingsHelp(
                    title: "Nemotron 3.5 ASR",
                    text: String(
                        localized:
                            "NVIDIA Nemotron 3.5 ASR Streaming Multilingual 0.6B. Запуск — FluidAudio (Apache 2.0)."
                    )
                )
            )

            modelRow(
                title: "Supertonic 3",
                role: String(localized: "Синтез речи"),
                size: "≈ " + ByteSizeFormatter.label(Int(VoiceTTSAssets.totalBytes)),
                isDownloaded: VoiceTTSAssets.hasAssets,
                help: SettingsHelp(
                    title: "Supertonic 3",
                    text: String(
                        localized:
                            "Supertonic 3 от Supertone. Веса под лицензией OpenRAIL-M, синтез — FluidAudio (Apache 2.0)."
                    )
                )
            )
        }
    }

    private func modelRow(
        title: String,
        role: String,
        size: String,
        isDownloaded: Bool,
        help: SettingsHelp
    ) -> some View {
        let status =
            isDownloaded
            ? String(localized: "Скачан")
            : String(localized: "Скачается при первом звонке")

        return GenerationRow {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    GenerationLabel(title: title, help: help)

                    Spacer(minLength: 8)

                    Text(verbatim: size)
                        .font(.system(.callout, design: .monospaced, weight: .medium))
                        .foregroundStyle(isDownloaded ? LAMColor.textPrimary : LAMColor.textTertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                HStack(spacing: 6) {
                    Group {
                        if isDownloaded {
                            Circle()
                                .fill(LAMColor.accent)
                        } else {
                            Circle()
                                .strokeBorder(LAMColor.textTertiary.opacity(0.5), lineWidth: 1)
                        }
                    }
                    .frame(width: 7, height: 7)

                    Text(verbatim: role + " · " + status)
                        .font(LAMFont.mono(11))
                        .foregroundStyle(isDownloaded ? LAMColor.textSecondary : LAMColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: "\(title), \(role), \(status), \(size)"))
            }
        }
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
