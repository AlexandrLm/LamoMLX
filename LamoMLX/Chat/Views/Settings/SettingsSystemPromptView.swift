import SwiftUI

/// System instruction on its own screen: state first, then a roomy editor,
/// then short guidance for writing a better instruction.
struct SettingsSystemPromptView: View {
    @Binding var draft: GenerationSettings
    @FocusState private var isEditorFocused: Bool

    private var prompt: String { draft.systemPrompt }
    private var isActive: Bool { draft.effectiveSystemPrompt != nil }
    private var isDefault: Bool { prompt == ModelCatalog.systemPrompt }
    private var characterCount: Int { prompt.count }
    private var estimatedTokens: Int {
        MetricsFormatter.estimatedTokens(text: prompt)
    }

    var body: some View {
        SettingsScreen(title: String(localized: "Системный промпт")) {
            VStack(spacing: 12) {
                hero
                editorCard
                tipsCard
            }
        }
        #if os(iOS)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()

                    Button(String(localized: "Готово")) {
                        isEditorFocused = false
                    }
                    .font(.system(.footnote, weight: .medium))
                }
            }
        #endif
    }

    // MARK: - Hero

    private var hero: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Инструкция"),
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
            subtitle: isActive ? String(localized: "\(characterCount) симв.") : String(localized: "пусто")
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
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isEditorFocused ? LAMColor.borderStrong : LAMColor.border,
                    lineWidth: isEditorFocused ? 1 : 0.75
                )
        )
        .overlay(alignment: .leading) {
            Capsule()
                .fill(LAMColor.signal)
                .frame(width: 2)
                .padding(.vertical, 12)
                .padding(.leading, 5)
                .opacity(isEditorFocused ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.18), value: isEditorFocused)
    }

    private var editorFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Circle()
                    .fill(isActive ? LAMColor.signal : LAMColor.textTertiary)
                    .frame(width: 4, height: 4)

                Text(isActive ? String(localized: "Инструкция включена") : String(localized: "Инструкция выключена"))
                    .font(LAMFont.micro(9.5))
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                Button(String(localized: "Очистить")) {
                    draft.systemPrompt = ""
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                .disabled(prompt.isEmpty)
                .help(String(localized: "Убрать системную инструкцию"))

                Button(String(localized: "Стандартный")) {
                    draft.systemPrompt = ModelCatalog.systemPrompt
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                .disabled(isDefault)
                .help(String(localized: "Вернуть стандартный системный промпт"))
            }
        }
    }

    // MARK: - Tips

    private var tipsCard: some View {
        SettingsCard(
            title: String(localized: "Как писать"),
            icon: "lightbulb",
            subtitle: nil
        ) {
            tipRow(
                icon: "person",
                title: String(localized: "Роль"),
                text: String(localized: "Скажите, кто отвечает: ассистент, редактор, наставник.")
            )

            LAMDivider()

            tipRow(
                icon: "globe",
                title: String(localized: "Язык"),
                text: String(localized: "Зафиксируйте язык ответа, если он может отличаться от вопроса.")
            )

            LAMDivider()

            tipRow(
                icon: "text.alignleft",
                title: String(localized: "Формат"),
                text: String(localized: "Опишите длину и структуру: списки, таблицы, без вступлений.")
            )
        }
    }

    private func tipRow(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(LAMColor.surfaceMuted)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(LAMColor.border, lineWidth: 0.75)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(text)
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
    }
}
