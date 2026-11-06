import SwiftUI

/// Sampling, output length and context budget for the next answers. Controls
/// are grouped by what they affect: response variety, answer size, memory.
struct SettingsGenerationView: View {
    @Binding var draft: GenerationSettings
    let weightsBytes: Int

    private var defaults: GenerationSettings { .defaults }

    var body: some View {
        SettingsScreen(title: String(localized: "Генерация")) {
            VStack(spacing: 10) {
                hero
                samplingCard
                outputCard
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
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

    private var isCustomized: Bool {
        let base = defaults
        return !isSame(draft.temperature, base.temperature)
            || !isSame(draft.topP, base.topP)
            || draft.topK != base.topK
            || !isSame(draft.repetitionPenalty, base.repetitionPenalty)
            || draft.maxTokens != base.maxTokens
            || draft.contextTokens != base.contextTokens
    }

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

    // MARK: - Sampling

    private var samplingCard: some View {
        SettingsCard(
            title: String(localized: "Сэмплинг"),
            icon: "dial.medium",
            subtitle: "T \(decimal(draft.temperature)) · top-p \(decimal(draft.topP))"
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
                valueText: decimal(draft.temperature),
                value: temperatureBinding,
                range: 0...2,
                step: 0.05,
                icon: "thermometer.medium",
                help: SettingsHelp(
                    title: String(localized: "Температура"),
                    text: String(
                        localized: "0 — повторяемые ответы, 2 — максимальная случайность. Здесь: \(temperatureTone)."
                    )
                ),
                isDefault: isSame(draft.temperature, defaults.temperature),
                onReset: { draft.temperature = defaults.temperature }
            )

            LAMDivider()

            SliderRow(
                title: "Top-p",
                valueText: decimal(draft.topP),
                value: topPBinding,
                range: 0.1...1,
                step: 0.05,
                icon: "chart.line.downtrend.xyaxis",
                help: SettingsHelp(
                    title: "Top-p",
                    text: String(localized: "Отсекает маловероятные токены по накопленной вероятности. 1,0 — без отсечения.")
                ),
                isDefault: isSame(draft.topP, defaults.topP),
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
                valueText: decimal(draft.repetitionPenalty),
                value: repetitionBinding,
                range: 1...1.5,
                step: 0.05,
                icon: "arrow.triangle.2.circlepath",
                help: SettingsHelp(
                    title: String(localized: "Штраф за повторы"),
                    text: String(localized: "1,0 — без штрафа. Выше 1,3 модель избегает повторов слишком настойчиво.")
                ),
                isDefault: isSame(
                    draft.repetitionPenalty,
                    defaults.repetitionPenalty
                ),
                onReset: { draft.repetitionPenalty = defaults.repetitionPenalty }
            )
        }
    }

    // MARK: - Output and context

    private var outputCard: some View {
        SettingsCard(
            title: String(localized: "Ответ и контекст"),
            icon: "text.append",
            subtitle: String(localized: "\(draft.contextTokens / 1024)K окно")
        ) {
            maxTokensControl

            LAMDivider()

            HStack(alignment: .center, spacing: 8) {
                CardSectionLabel(title: String(localized: "Окно контекста"))

                SettingsInfoButton(
                    help: SettingsHelp(
                        title: String(localized: "Окно контекста"),
                        text: String(
                            localized: "Сколько токенов модель удерживает между сообщениями. Больше окна — больше памяти под KV-кэш."
                        )
                    ),
                    side: 16
                )

                Spacer(minLength: 8)

                Text("KV ≈ \(MemorySizeFormatter.label(draft.estimatedKVCacheBytes))")
                    .font(LAMFont.mono(9))
                    .foregroundStyle(LAMColor.textSecondary)
                    .monospacedDigit()
            }

            contextChips

            budgetSummary

            LAMDivider()

            HStack(alignment: .center, spacing: 8) {
                CardSectionLabel(title: String(localized: "Память"))

                Spacer(minLength: 8)

                Text("≈ \(MemorySizeFormatter.label(estimatedTotalBytes))")
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            memoryBar

            if let memoryWarning {
                Label(memoryWarning, systemImage: "exclamationmark.triangle")
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LAMDivider()

            HStack(alignment: .center, spacing: 8) {
                Text(String(localized: "Применяется к следующему ответу"))
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Button(String(localized: "Сбросить")) {
                    resetSettings()
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                .disabled(!isCustomized)
                .help(String(localized: "Вернуть параметры по умолчанию, сохранив системный промпт"))
            }
        }
    }

    private var maxTokenLimit: Int {
        GenerationSettings.maxOutputTokens(for: draft.contextTokens)
    }

    private var maxTokenPresets: [Int] {
        [512, 1024, 2048, 4096, 8192, 16_384].filter { $0 <= maxTokenLimit }
    }

    private var maxTokensControl: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 6) {
                    Text(String(localized: "Максимум ответа"))
                        .font(.system(.footnote, weight: .medium))
                        .foregroundStyle(LAMColor.textPrimary)

                    SettingsInfoButton(
                        help: SettingsHelp(
                            title: String(localized: "Максимум ответа"),
                            text: String(localized: "Введите число или выберите пресет. Ответ может закончиться раньше.")
                        ),
                        side: 16
                    )
                }

                Spacer(minLength: 8)

                GenerationTokenField(
                    value: $draft.maxTokens,
                    range: 128...maxTokenLimit,
                    step: 128
                )
            }

            HStack(spacing: 6) {
                ForEach(maxTokenPresets, id: \.self) { tokens in
                    tokenPreset(tokens)
                }

                Spacer(minLength: 0)
            }

        }
    }

    private func tokenPreset(_ tokens: Int) -> some View {
        let isSelected = draft.maxTokens == tokens

        return Button {
            draft.maxTokens = tokens
        } label: {
            Text(tokenLabel(tokens))
                .font(.system(.caption2, design: .monospaced, weight: .medium))
                .foregroundStyle(
                    isSelected ? LAMColor.onSignal : LAMColor.textSecondary
                )
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(
                        isSelected ? LAMColor.signal : LAMColor.surfaceMuted
                    )
                )
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? Color.clear : LAMColor.border,
                        lineWidth: 0.75
                    )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "\(tokens) токенов"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func tokenLabel(_ tokens: Int) -> String {
        tokens >= 1024 ? "\(tokens / 1024)K" : "\(tokens)"
    }

    private var contextChips: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 74), spacing: 8)],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(contextOptions, id: \.self) { tokens in
                let isSelected = draft.contextTokens == tokens

                Button {
                    selectContext(tokens)
                } label: {
                    Text("\(tokens / 1024)K")
                        .font(.system(.caption, design: .monospaced, weight: .medium))
                        .foregroundStyle(
                            isSelected ? LAMColor.onSignal : LAMColor.textSecondary
                        )
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    isSelected
                                        ? LAMColor.signal : LAMColor.surfaceMuted
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.clear : LAMColor.border,
                                    lineWidth: 0.75
                                )
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Окно \(tokens / 1024) тысяч токенов"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var budgetSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(localized: "Бюджет ответа"))
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(0.6)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                Text("\(draft.maxTokens.formatted()) / \(draft.contextTokens.formatted())")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            LAMProgressBar(value: outputShare)
        }
    }

    private var outputShare: Double {
        Double(draft.maxTokens) / Double(max(draft.contextTokens, 1))
    }

    // MARK: - Memory

    private var memoryBar: some View {
        let weightsShare = min(
            1,
            Double(weightsBytes) / Double(physicalMemory)
        )
        let kvShare = min(
            1 - weightsShare,
            Double(draft.estimatedKVCacheBytes) / Double(physicalMemory)
        )
        let usedShare = weightsShare + kvShare

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(localized: "Веса и KV-кэш"))
                    .font(.system(.footnote))
                    .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                Text(
                    String(
                        localized:
                            "\(usedShare.formatted(.percent.precision(.fractionLength(0)))) из \(MemorySizeFormatter.label(physicalMemory))"
                    )
                )
                .font(.system(.footnote, design: .monospaced, weight: .medium))
                .foregroundStyle(usedShare > 0.5 ? LAMColor.warning : LAMColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }

            LAMDotMeter(
                segments: [
                    LAMDotMeter.Segment(
                        fraction: weightsShare,
                        color: LAMColor.accent
                    ),
                    LAMDotMeter.Segment(
                        fraction: kvShare,
                        color: LAMColor.accent.opacity(0.35)
                    ),
                ],
                dotDiameter: 3.4,
                dotSpacing: 3.2
            )
            .accessibilityHidden(true)

            HStack(spacing: 14) {
                legend(
                    title: String(localized: "Веса"),
                    value: weightsBytes,
                    color: LAMColor.accent
                )
                legend(
                    title: String(localized: "KV-кэш ≈"),
                    value: draft.estimatedKVCacheBytes,
                    color: LAMColor.accent.opacity(0.35)
                )
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func legend(title: String, value: Int, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)

            Text(title)
                .font(LAMFont.mono(9))
                .foregroundStyle(LAMColor.textTertiary)

            Text(MemorySizeFormatter.label(value))
                .font(LAMFont.mono(9))
                .foregroundStyle(LAMColor.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var physicalMemory: Int {
        max(Int(ProcessInfo.processInfo.physicalMemory), 1)
    }

    private var estimatedTotalBytes: Int {
        weightsBytes + draft.estimatedKVCacheBytes
    }

    // MARK: - Bindings and helpers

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

    private var temperatureTone: String {
        if draft.temperature < 0.35 { return String(localized: "почти без вариативности") }
        if draft.temperature < 0.8 { return String(localized: "умеренное разнообразие") }
        if draft.temperature < 1.3 { return String(localized: "заметное разнообразие") }
        return String(localized: "сильная случайность")
    }

    private func decimal(_ value: Float) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1)))
    }

    private func isSame(_ lhs: Float, _ rhs: Float) -> Bool {
        abs(lhs - rhs) < 0.0001
    }

    private var contextOptions: [Int] {
        #if os(iOS)
            // 131K/262K KV-cache does not fit phones or most iPads.
            return GenerationSettings.contextOptions.filter { $0 <= 65_536 }
        #else
            return GenerationSettings.contextOptions
        #endif
    }

    private func selectContext(_ tokens: Int) {
        guard draft.contextTokens != tokens else { return }
        draft.contextTokens = tokens
        draft.maxTokens = min(
            draft.maxTokens,
            GenerationSettings.maxOutputTokens(for: tokens)
        )
    }

    private func resetSettings() {
        var reset = GenerationSettings.defaults
        reset.systemPrompt = draft.systemPrompt
        draft = reset
    }

    private var memoryWarning: String? {
        let total = draft.estimatedKVCacheBytes + weightsBytes
        let physical = Int(ProcessInfo.processInfo.physicalMemory)
        if physical > 0, total > physical / 2 {
            return
                String(localized: "Веса и KV-кэш ≈ \(MemorySizeFormatter.label(total)) — больше половины памяти устройства (\(MemorySizeFormatter.label(physical))). Приложение может быть остановлено системой.")
        }
        if draft.estimatedKVCacheBytes > 1_500_000_000 {
            return
                String(localized: "KV-кэш займёт примерно \(MemorySizeFormatter.label(draft.estimatedKVCacheBytes)) — на телефоне это может закончиться нехваткой памяти.")
        }
        return nil
    }
}
