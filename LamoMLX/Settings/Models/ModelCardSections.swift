import SwiftUI

/// Cards of small models, in columns where the window is wide enough.
struct ModelCardGrid<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        LazyVGrid(
            columns: [
                // A name, a size and a button need this much.
                GridItem(.adaptive(minimum: 350), spacing: LAMSpace.cards, alignment: .top)
            ],
            alignment: .leading,
            spacing: LAMSpace.cards
        ) {
            content
        }
    }
}

/// The two models of a voice call. Used by the voice and the storage screens.
struct VoiceModelsSection: View {
    let title: String
    let library: ModelLibrary

    var body: some View {
        SettingsSectionLabel(
            title: title,
            help: SettingsHelp(
                title: title,
                text: String(localized: "Скачиваются при первом звонке и работают офлайн")
            ),
            showsDivider: false
        )

        ModelCardGrid {
            ForEach(VoiceModel.allCases) { voice in
                VoiceModelCard(voice: voice, library: library)
            }
        }
    }
}

/// The optional models that help notebooks. Used by the storage screen and by
/// both notebook settings screens.
struct CompanionModelsSection: View {
    let library: ModelLibrary

    var body: some View {
        SettingsSectionLabel(
            title: String(localized: "Дополнительные модели"),
            help: SettingsHelp(
                title: String(localized: "Дополнительные модели"),
                text: String(
                    localized:
                        "Помогают блокнотам искать и распознавать документы. Без них всё работает на системном поиске и OCR Apple."
                )
            ),
            showsDivider: false
        )

        ModelCardGrid {
            ForEach(CompanionModel.allCases) { companion in
                CompanionModelCard(companion: companion, library: library)
            }
        }
    }
}
