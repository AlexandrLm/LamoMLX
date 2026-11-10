import SwiftUI

extension SettingsGenerationView {
    // MARK: - Hero

    var hero: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Генерация"),
            title: String(localized: "Характер ответов"),
            summary:
                String(localized: "Профиль задаёт характер ответов, сэмплинг — разнообразие, а лимиты — сколько модель может сказать и удержать в контексте."),
            status: SettingsHeroStatus(
                label: isCustomized ? String(localized: "Изменены") : String(localized: "По умолчанию"),
                tint: isCustomized ? LAMColor.textPrimary : LAMColor.textSecondary,
                isActive: isCustomized
            )
        ) {
            LAMTag(text: "T \(decimal(draft.temperature))")
                .fixedSize()
            LAMTag(text: "top-p \(decimal(draft.topP))")
                .fixedSize()
            LAMTag(text: String(localized: "\(draft.maxTokens.formatted()) ток."))
                .fixedSize()
            LAMTag(text: "\(draft.contextTokens / 1024)K")
                .fixedSize()
        }
    }
}
