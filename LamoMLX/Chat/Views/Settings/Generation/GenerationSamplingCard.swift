import SwiftUI

/// Response variety: the profile picker and the four sampling controls.
struct GenerationSamplingCard: View {
    @Binding var draft: GenerationSettings

    private var defaults: GenerationSettings { GenerationDraft.defaults }

    var body: some View {
        SettingsCard(
            title: String(localized: "Сэмплинг"),
            icon: "dial.medium",
            subtitle:
                "T \(GenerationDraft.decimal(draft.temperature)) · top-p \(GenerationDraft.decimal(draft.topP))"
        ) {
            profilePicker

            LAMDivider()

            SamplingShapeView(
                temperature: draft.temperature,
                topP: draft.topP,
                topK: draft.topK
            )

            LAMDivider()

            SliderRow(
                title: String(localized: "Температура"),
                valueText: GenerationDraft.decimal(draft.temperature),
                value: temperatureBinding,
                range: 0...2,
                step: 0.05,
                icon: "thermometer.medium",
                help: SettingsHelp(
                    title: String(localized: "Температура"),
                    text: String(
                        localized:
                            "0 — повторяемые ответы, 2 — максимальная случайность. Здесь: \(GenerationDraft.temperatureTone(draft.temperature))."
                    )
                ),
                isDefault: GenerationDraft.isSame(draft.temperature, defaults.temperature),
                onReset: { draft.temperature = defaults.temperature }
            )

            LAMDivider()

            SliderRow(
                title: "Top-p",
                valueText: GenerationDraft.decimal(draft.topP),
                value: topPBinding,
                range: 0.1...1,
                step: 0.05,
                icon: "chart.line.downtrend.xyaxis",
                help: SettingsHelp(
                    title: "Top-p",
                    text: String(localized: "Отсекает маловероятные токены по накопленной вероятности. 1,0 — без отсечения.")
                ),
                isDefault: GenerationDraft.isSame(draft.topP, defaults.topP),
                onReset: { draft.topP = defaults.topP }
            )

            LAMDivider()

            GenerationStepRow(
                title: "Top-k",
                help: SettingsHelp(
                    title: "Top-k",
                    text: String(localized: "Сколько наиболее вероятных токенов рассматривать. 0 отключает ограничение.")
                ),
                valueText: "\(draft.topK)",
                value: $draft.topK,
                range: 0...100,
                step: 10,
                icon: "list.number",
                isDefault: draft.topK == defaults.topK,
                onReset: { draft.topK = defaults.topK }
            )

            LAMDivider()

            SliderRow(
                title: String(localized: "Штраф за повторы"),
                valueText: GenerationDraft.decimal(draft.repetitionPenalty),
                value: repetitionBinding,
                range: 1...1.5,
                step: 0.05,
                icon: "arrow.triangle.2.circlepath",
                help: SettingsHelp(
                    title: String(localized: "Штраф за повторы"),
                    text: String(localized: "1,0 — без штрафа. Выше 1,3 модель избегает повторов слишком настойчиво.")
                ),
                isDefault: GenerationDraft.isSame(
                    draft.repetitionPenalty,
                    defaults.repetitionPenalty
                ),
                onReset: { draft.repetitionPenalty = defaults.repetitionPenalty }
            )
        }
    }

    // MARK: - Profile

    private var activeCharacter: GenerationCharacter? {
        GenerationCharacter.allCases.first { $0.matches(draft) }
    }

    private var profilePicker: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                CardSectionLabel(title: String(localized: "Профиль ответа"))

                SettingsInfoButton(
                    help: SettingsHelp(
                        title: String(localized: "Профиль ответа"),
                        text: String(localized: "Профиль меняет T, top-p и top-k. Лимиты ответа — ниже.")
                    ),
                    side: 16
                )

                Spacer(minLength: 8)

                if activeCharacter == nil {
                    Text(String(localized: "свой"))
                        .font(LAMFont.micro(9))
                        .tracking(0.8)
                        .textCase(.uppercase)
                        .foregroundStyle(LAMColor.textTertiary)
                }
            }

            HStack(spacing: 6) {
                ForEach(GenerationCharacter.allCases) { character in
                    characterButton(character)
                }
            }
        }
    }

    private func characterButton(_ character: GenerationCharacter) -> some View {
        let isSelected = character.matches(draft)

        return Button {
            withAnimation(.easeOut(duration: 0.22)) {
                draft.temperature = character.temperature
                draft.topP = character.topP
                draft.topK = character.topK
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: character.icon)
                        .font(.system(size: 11, weight: .medium))

                    Text(character.title)
                        .font(.system(.caption, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 0)

                    if isSelected {
                        Circle()
                            .fill(LAMColor.accent)
                            .frame(width: 4, height: 4)
                    }
                }
                .foregroundStyle(
                    isSelected ? LAMColor.textPrimary : LAMColor.textSecondary
                )

                Text(character.detail)
                    .font(LAMFont.mono(8.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isSelected
                            ? LAMColor.accent.opacity(0.12)
                            : LAMColor.surfaceMuted
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? LAMColor.accent.opacity(0.55)
                            : LAMColor.border,
                        lineWidth: isSelected ? 1 : 0.75
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(character.title), \(character.detail)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Bindings

    private var temperatureBinding: Binding<Double> {
        Binding(
            get: { Double(draft.temperature) },
            set: { draft.temperature = Float($0) }
        )
    }

    private var topPBinding: Binding<Double> {
        Binding(
            get: { Double(draft.topP) },
            set: { draft.topP = Float($0) }
        )
    }

    private var repetitionBinding: Binding<Double> {
        Binding(
            get: { Double(draft.repetitionPenalty) },
            set: { draft.repetitionPenalty = Float($0) }
        )
    }
}
