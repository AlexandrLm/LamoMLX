import SwiftUI

/// Настройки блокнота и дополнительные модели: эмбеддинги, переранжировщик
/// и OCR. Всё скачивается только по нажатию.
struct NotebookSettingsView: View {
    @Bindable var notebooks: NotebookController

    var body: some View {
        NavigationStack {
            Form {
                answersSection
                modelSection
                optionalModelsSection
            }
            .formStyle(.grouped)
            .navigationTitle("Настройки блокнота")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheetCloseToolbar()
        }
    }

    private var answersSection: some View {
        Section {
            Toggle(
                "Дополнять общими знаниями",
                isOn: Binding(
                    get: { notebooks.current?.allowsGeneralKnowledge ?? false },
                    set: { notebooks.setAllowsGeneralKnowledge($0) })
            )
            .disabled(notebooks.current == nil)
            Toggle("Конспекты в фоне", isOn: $notebooks.backgroundGuidesEnabled)
        } header: {
            Text("Ответы")
        } footer: {
            Text(
                "Без общих знаний модель отвечает только по источникам и честно говорит, если ответа в них нет. Конспекты в фоне пишет загруженная модель; на iPhone — только при зарядке."
            )
        }
    }

    private var modelSection: some View {
        let variant = notebooks.chat.variant
        let profile = notebooks.profile
        let budget = NotebookBudget.make(
            variant: variant, profile: profile, thinking: false,
            prefillTokensPerSecond: PrefillSpeedStore.speed(for: variant.id),
            extraResidentBytes: 0)
        return Section {
            LabeledContent("Модель", value: variant.title)
            LabeledContent("Окно блокнота", value: tokens(budget.contextTokens))
            LabeledContent("Источники целиком", value: String(localized: "до \(tokens(budget.fullModeTokens))"))
            LabeledContent("Фрагментов в ответе", value: "\(profile.maxPassages)")
            if profile.pageImages > 0 {
                LabeledContent("Страницы-картинки", value: "\(profile.pageImages)")
            }
        } header: {
            Text("Текущая модель")
        } footer: {
            Text(
                "Блокнот использует модель из чата. Если все отмеченные источники помещаются в окно, модель читает их целиком; иначе — найденные фрагменты. Окно подбирается по памяти устройства и скорости модели."
            )
        }
    }

    private var optionalModelsSection: some View {
        Section {
            ForEach(CompanionModel.allCases) { companion in
                CompanionModelRow(companion: companion, library: notebooks.library)
            }
            if notebooks.isRerankerDownloaded {
                Toggle("Переранжировать фрагменты", isOn: $notebooks.rerankerEnabled)
            }
        } header: {
            Text("Дополнительные модели")
        } footer: {
            Text(
                "Без них блокнот работает на системном поиске и распознавании Apple. Модели общие для всех блокнотов; удалить их можно здесь или в «Настройки → Хранилище»."
            )
        }
    }

    private func tokens(_ value: Int) -> String {
        String(localized: "\(LAMFormat.compactCount(value)) ток.")
    }
}
