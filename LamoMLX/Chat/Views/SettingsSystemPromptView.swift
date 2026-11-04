import SwiftUI

/// System instruction on its own screen, with room to read and edit it.
struct SettingsSystemPromptView: View {
    @Binding var draft: GenerationSettings

    var body: some View {
        SettingsScreen(title: "Системный промт") {
            SettingsCard(
                title: "Инструкция",
                icon: "text.bubble",
                subtitle: "\(draft.systemPrompt.count.formatted()) символов"
            ) {
                Text(
                    "Модель получает этот текст в начале каждого диалога. Пустое поле отключает инструкцию."
                )
                .font(LAMFont.body(13))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

                ZStack(alignment: .topLeading) {
                    if draft.systemPrompt.isEmpty {
                        Text("Например: отвечай кратко, дружелюбно и только по-русски.")
                            .font(LAMFont.body(14))
                            .foregroundStyle(LAMColor.textTertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }

                    TextEditor(text: $draft.systemPrompt)
                        .font(LAMFont.body(14))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineSpacing(3)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 180)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LAMColor.surfaceMuted)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(LAMColor.border, lineWidth: 0.75)
                )

                HStack(spacing: 12) {
                    Spacer(minLength: 8)

                    Button("Вернуть стандартный") {
                        draft.systemPrompt = ModelCatalog.systemPrompt
                    }
                    .font(LAMFont.label(11))
                    .disabled(draft.systemPrompt == ModelCatalog.systemPrompt)
                    .help("Вернуть стандартный системный промт")
                }
            }
        }
    }
}
