import SwiftUI

/// Settings → Notebooks: app-wide notebook behaviour, the model notebooks
/// answer with and their helper models. Per-notebook switches stay in the
/// notebook's own settings.
struct SettingsNotebooksView: View {
    let notebooks: NotebookController

    var body: some View {
        SettingsScreen(title: String(localized: "Блокноты")) {
            VStack(spacing: 0) {
                SettingsHeaderRow(
                    title: String(localized: "Для всех блокнотов"),
                    subtitle: String(
                        localized: "Ответы по источникам настраиваются в самом блокноте.")
                )
                SettingsGroup { NotebookBehaviourRows(notebooks: notebooks) }
                NotebookModelSection(notebooks: notebooks)
                CompanionModelsSection(library: notebooks.library)
            }
        }
        .task { notebooks.library.refresh() }
    }
}
