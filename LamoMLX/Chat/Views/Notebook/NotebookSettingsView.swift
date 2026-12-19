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
            NotebookOptionalModelRow(
                title: "EmbeddingGemma 2",
                detail: String(localized: "Поиск по смыслу, ~1,3 ГБ"),
                isDownloaded: notebooks.isEmbeddingModelDownloaded,
                progress: notebooks.embeddingDownloadProgress,
                onDownload: notebooks.downloadEmbeddingModel)
            NotebookOptionalModelRow(
                title: "Qwen3-Reranker 0.6B",
                detail: String(localized: "Точнее выбирает фрагменты, ~350 МБ"),
                isDownloaded: notebooks.isRerankerDownloaded,
                progress: notebooks.rerankerDownloadProgress,
                onDownload: notebooks.downloadReranker)
            if notebooks.isRerankerDownloaded {
                Toggle("Переранжировать фрагменты", isOn: $notebooks.rerankerEnabled)
            }
            NotebookOptionalModelRow(
                title: "OvisOCR3",
                detail: String(localized: "Точное распознавание сканов и таблиц, ~1,7 ГБ"),
                isDownloaded: notebooks.isOCRModelDownloaded,
                progress: notebooks.ocrDownloadProgress,
                onDownload: notebooks.downloadOCRModel)
        } header: {
            Text("Дополнительные модели")
        } footer: {
            Text(
                "Без них блокнот работает на системном поиске и распознавании Apple. Сканы, распознанные моделью, отмечаются в меню источника: «Распознать точнее»."
            )
        }
    }

    private func tokens(_ value: Int) -> String {
        String(localized: "\(LAMFormat.compactCount(value)) ток.")
    }
}

struct NotebookOptionalModelRow: View {
    let title: String
    let detail: String
    let isDownloaded: Bool
    let progress: Double?
    let onDownload: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LAMFont.label(14))
                Text(detail)
                    .font(LAMFont.micro(11))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            Spacer(minLength: 8)
            if isDownloaded {
                Label("Скачана", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(LAMColor.accent)
                    .accessibilityLabel(String(localized: "Скачана"))
            } else if let progress {
                ProgressView(value: progress)
                    .frame(width: 80)
                    .tint(LAMColor.accent)
            } else {
                Button("Скачать", action: onDownload)
                    .buttonStyle(.bordered)
            }
        }
    }
}
