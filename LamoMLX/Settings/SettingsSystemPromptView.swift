import SwiftUI

/// System instruction on its own screen: state first, then a roomy editor,
/// then short guidance for writing a better instruction.
struct SettingsSystemPromptView: View {
    @Binding var draft: GenerationSettings
    let variant: ModelVariant
    @FocusState private var isEditorFocused: Bool

    private var prompt: String { draft.systemPrompt }
    private var isActive: Bool { draft.effectiveSystemPrompt != nil }
    private var defaultPrompt: String { ModelCatalog.defaultSystemPrompt(for: variant) }
    private var isDefault: Bool { prompt == defaultPrompt }
    private var characterCount: Int { prompt.count }
    private var estimatedTokens: Int {
        MetricsFormatter.estimatedTokens(text: prompt)
    }

    var body: some View {
        SettingsScreen(title: String(localized: "Системный промпт")) {
            VStack(spacing: 0) {
                SettingsHeaderRow(
                    title: String(localized: "Правила для каждого ответа"),
                    subtitle: String(
                        localized:
                            "Модель получает этот текст в начале диалога. Пустое поле отключает системную инструкцию."
                    ),
                    status: isActive ? String(localized: "Активен") : String(localized: "Отключён"),
                    isActive: isActive
                )

                SettingsSectionLabel(
                    title: String(localized: "Текст инструкции"), help: writingHelp,
                    showsDivider: false)

                VStack(spacing: 12) {
                    editor
                    editorFooter
                }
            }
        }
        .keyboardDoneToolbar(isFocused: $isEditorFocused)
    }

    // MARK: - Editor

    private var writingHelp: SettingsHelp {
        SettingsHelp(
            title: String(localized: "Как писать"),
            text: variant.prefersEnglishInstructions
                ? String(
                    localized:
                        "Роль: скажите, кто отвечает. Язык: зафиксируйте язык ответа. Формат: опишите длину и структуру — списки, таблицы, без вступлений. Эта модель лучше понимает английскую инструкцию, поэтому стандартный текст на английском."
                )
                : String(
                    localized:
                        "Роль: скажите, кто отвечает. Язык: зафиксируйте язык ответа. Формат: опишите длину и структуру — списки, таблицы, без вступлений."
                )
        )
    }

    private var editor: some View {
        LAMTextEditor(
            text: $draft.systemPrompt,
            prompt: String(localized: "Например: отвечай кратко, дружелюбно и только по-русски."),
            minHeight: 220
        )
        .focused($isEditorFocused)
        .lamField(isFocused: isEditorFocused)
        .accessibilityLabel(String(localized: "Текст инструкции"))
    }

    private var editorFooter: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                counter
                Spacer(minLength: 8)
                actionButtons
            }
            VStack(alignment: .leading, spacing: 10) {
                counter
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    actionButtons
                }
            }
        }
    }

    /// Lives under the editor rather than in the hero: while typing, the
    /// keyboard hides everything above, and this is the number people watch.
    private var counter: some View {
        Text(counterText)
            .font(LAMFont.mono)
            .foregroundStyle(LAMColor.textTertiary)
            .monospacedDigit()
            .contentTransition(.numericText())
            .lineLimit(1)
    }

    private var counterText: String {
        guard isActive else { return String(localized: "Отключён") }
        // `count` walks the whole string; read it once per pass.
        let count = characterCount
        return String(localized: "\(count) симв. · ≈ \(LAMFormat.decimal(estimatedTokens)) ток.")
    }

    private var actionButtons: some View {
        HStack(spacing: 8) {
            Button(String(localized: "Очистить")) {
                draft.systemPrompt = ""
            }
            .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            .disabled(prompt.isEmpty)
            .help(String(localized: "Убрать системную инструкцию"))

            Button(String(localized: "Стандартный")) {
                draft.systemPrompt = defaultPrompt
            }
            .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            .disabled(isDefault)
            .help(String(localized: "Вернуть стандартный системный промпт"))
        }
    }
}

#if DEBUG
    #Preview("Системный промпт") {
        @Previewable @State var draft = GenerationSettings.defaults
        NavigationStack {
            SettingsSystemPromptView(draft: $draft, variant: .fourBit)
        }
    }
#endif
