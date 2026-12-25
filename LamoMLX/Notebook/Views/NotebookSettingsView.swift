import SwiftUI

/// Settings of the open notebook, plus the optional models it can use:
/// embeddings, reranker and OCR. Everything downloads only on request.
struct NotebookSettingsView: View {
    let notebooks: NotebookController

    var body: some View {
        NavigationStack {
            SettingsScreen(title: String(localized: "Настройки блокнота")) {
                VStack(spacing: 0) {
                    header
                    SettingsGroup {
                        generalKnowledgeRow
                        NotebookBehaviourRows(notebooks: notebooks)
                    }
                    NotebookModelSection(notebooks: notebooks)
                    CompanionModelsSection(library: notebooks.library)
                    SettingsFootnote(
                        text: String(
                            localized:
                                "Изменения сохраняются автоматически и применяются к следующему ответу."
                        ))
                }
            }
            .sheetCloseToolbar()
        }
    }

    private var header: some View {
        SettingsHeaderRow(
            title: notebooks.current?.title ?? String(localized: "Блокнот"),
            subtitle: notebooks.current == nil
                ? String(localized: "Откройте блокнот, чтобы менять его поведение.")
                : allowsGeneralKnowledge.wrappedValue
                    ? String(localized: "С общими знаниями")
                    : String(localized: "Только по источникам")
        )
    }

    private var generalKnowledgeRow: some View {
        SettingsToggleRow(
            title: String(localized: "Дополнять общими знаниями"),
            isOn: allowsGeneralKnowledge,
            help: SettingsHelp(
                title: String(localized: "Дополнять общими знаниями"),
                text: String(
                    localized:
                        "Без общих знаний модель отвечает только по источникам и честно говорит, если ответа в них нет. С ними она может добавить знания из обучения и прямо сказать, что эта часть ответа не из документов."
                )
            ),
            isEnabled: notebooks.current != nil
        )
    }

    private var allowsGeneralKnowledge: Binding<Bool> {
        Binding(
            get: { notebooks.current?.allowsGeneralKnowledge ?? false },
            set: { notebooks.setAllowsGeneralKnowledge($0) }
        )
    }
}

#if DEBUG
    #Preview("Настройки блокнота") {
        let model = ChatModel.preview()
        let library = ModelLibrary.preview(downloaded: [])
        NotebookSettingsView(
            notebooks: NotebookController(chat: model, library: library)
        )
    }
#endif
