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
            VStack(spacing: 14) {
                hero
                editorCard
            }
        }
        .keyboardDoneToolbar(isFocused: $isEditorFocused)
    }

    // MARK: - Hero

    private var hero: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Инструкция"),
            icon: "text.bubble",
            title: String(localized: "Правила для каждого ответа"),
            summary:
                String(localized: "Модель получает этот текст в начале диалога. Пустое поле отключает системную инструкцию."),
            status: SettingsHeroStatus(
                label: isActive ? String(localized: "Активен") : String(localized: "Отключён"),
                tint: isActive ? LAMColor.textPrimary : LAMColor.textTertiary,
                isActive: isActive
            )
        ) {
            LAMTag(text: String(localized: "\(characterCount) символов"))
                .fixedSize()
            LAMTag(text: String(localized: "≈ \(estimatedTokens.formatted()) ток."))
                .fixedSize()
            if !isDefault {
                LAMTag(text: String(localized: "свой текст"))
                    .fixedSize()
            }
        }
    }

    // MARK: - Editor

    private var editorCard: some View {
        SettingsCard(
            title: String(localized: "Текст инструкции"),
            icon: "text.cursor",
            subtitle: isActive ? String(localized: "\(characterCount) симв.") : String(localized: "пусто"),
            info: SettingsHelp(
                title: String(localized: "Как писать"),
                text: variant.prefersEnglishInstructions
                    ? String(
                        localized: "Роль: скажите, кто отвечает. Язык: зафиксируйте язык ответа. Формат: опишите длину и структуру — списки, таблицы, без вступлений. Эта модель лучше понимает английскую инструкцию, поэтому стандартный текст на английском."
                    )
                    : String(
                        localized: "Роль: скажите, кто отвечает. Язык: зафиксируйте язык ответа. Формат: опишите длину и структуру — списки, таблицы, без вступлений."
                    )
            )
        ) {
            editor
            editorFooter
        }
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if prompt.isEmpty {
                Text(String(localized: "Например: отвечай кратко, дружелюбно и только по-русски."))
                    .font(LAMFont.body(14))
                    .foregroundStyle(LAMColor.textTertiary)
                    .padding(.horizontal, 17)
                    .padding(.vertical, 14)
                    .allowsHitTesting(false)
            }

            TextEditor(text: $draft.systemPrompt)
                .font(LAMFont.body(14))
                .foregroundStyle(LAMColor.textPrimary)
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .focused($isEditorFocused)
                .frame(minHeight: 220)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
        .lamSurface(
            RoundedRectangle(cornerRadius: 12, style: .continuous),
            fill: LAMColor.surfaceMuted,
            border: isEditorFocused ? LAMColor.borderStrong : LAMColor.border,
            borderWidth: isEditorFocused ? 1 : 0.75
        )
        .overlay(alignment: .leading) {
            Capsule()
                .fill(LAMColor.accent)
                .frame(width: 2)
                .padding(.vertical, 12)
                .padding(.leading, 5)
                .opacity(isEditorFocused ? 1 : 0)
        }
        .lamAnimation(.easeOut(duration: 0.18), value: isEditorFocused)
    }

    private var editorFooter: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                statusCaption
                Spacer(minLength: 8)
                actionButtons
            }
            VStack(alignment: .leading, spacing: 10) {
                statusCaption
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    actionButtons
                }
            }
        }
    }

    private var statusCaption: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isActive ? LAMColor.accent : LAMColor.textTertiary)
                .frame(width: 4, height: 4)

            Text(isActive ? String(localized: "Инструкция включена") : String(localized: "Инструкция выключена"))
                .font(LAMFont.micro(9.5))
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
        }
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
