import SwiftUI

/// Sampling, output length and context budget for the next answers. Controls
/// are grouped by what they affect: response variety, answer size, memory.
struct SettingsGenerationView: View {
    @Binding var draft: GenerationSettings
    let weightsBytes: Int

    private var defaults: GenerationSettings { .defaults }

    var body: some View {
        SettingsScreen(title: "Генерация") {
            VStack(spacing: 12) {
                hero
                samplingCard
                outputCard
                memoryCard
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        SettingsHeroCard(
            eyebrow: "Генерация",
            title: "Характер ответов",
            summary:
                "Сэмплинг задаёт разнообразие, а лимиты — сколько модель может сказать за один ответ и удержать в контексте.",
            status: SettingsHeroStatus(
                label: isCustomized ? "Изменены" : "По умолчанию",
                tint: isCustomized ? LAMColor.textPrimary : LAMColor.textSecondary,
                isActive: isCustomized
            )
        ) {
            LAMTag(text: "T \(decimal(draft.temperature))")
                .fixedSize()
            LAMTag(text: "top-p \(decimal(draft.topP))")
                .fixedSize()
            LAMTag(text: "\(draft.maxTokens.formatted()) ток.")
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

    // MARK: - Sampling

    private var samplingCard: some View {
        SettingsCard(
            title: "Сэмплинг",
            icon: "dial.medium",
            subtitle: "T \(decimal(draft.temperature)) · top-p \(decimal(draft.topP))"
        ) {
            Text("Низкие значения дают предсказуемые ответы, высокие — более свободные.")
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            SliderRow(
                title: "Температура",
                valueText: decimal(draft.temperature),
                value: temperatureBinding,
                range: 0...2,
                step: 0.05,
                icon: "thermometer.medium",
                hint:
                    "0 — повторяемые ответы, 2 — максимальная случайность. Здесь: \(temperatureTone).",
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
                hint:
                    "Отсекает маловероятные токены по накопленной вероятности. 1,0 — без отсечения.",
                isDefault: isSame(draft.topP, defaults.topP),
                onReset: { draft.topP = defaults.topP }
            )

            LAMDivider()

            GenerationStepRow(
                title: "Top-k",
                hint:
                    "Сколько наиболее вероятных токенов рассматривать. 0 отключает ограничение.",
                valueText: "\(draft.topK)",
                value: $draft.topK,
                range: 0...100,
                step: 10
            )

            LAMDivider()

            SliderRow(
                title: "Штраф за повторы",
                valueText: decimal(draft.repetitionPenalty),
                value: repetitionBinding,
                range: 1...1.5,
                step: 0.05,
                icon: "arrow.triangle.2.circlepath",
                hint:
                    "1,0 — без штрафа. Выше 1,3 модель избегает повторов слишком настойчиво.",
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
            title: "Ответ и контекст",
            icon: "text.append",
            subtitle: "\(draft.contextTokens / 1024)K окно"
        ) {
            GenerationStepRow(
                title: "Максимум ответа",
                hint:
                    "Верхняя граница длины одного ответа. Модель может закончить раньше.",
                valueText: "\(draft.maxTokens.formatted())",
                value: $draft.maxTokens,
                range: 128...GenerationSettings.maxOutputTokens(for: draft.contextTokens),
                step: 128
            )

            LAMDivider()

            CardSectionLabel(title: "Окно контекста")

            Text(
                "Сколько токенов модель удерживает между сообщениями. Больше окна — больше памяти под KV-кэш."
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

            contextChips

            budgetSummary
        }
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
                .accessibilityLabel("Окно \(tokens / 1024) тысяч токенов")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var budgetSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Бюджет ответа")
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

            Text(
                "Остальное окно делят системный промпт и история. Лимит вывода не больше окна минус \(GenerationSettings.promptReserveTokens.formatted()) токенов."
            )
            .font(LAMFont.mono(9.5))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var outputShare: Double {
        Double(draft.maxTokens) / Double(max(draft.contextTokens, 1))
    }

    // MARK: - Memory

    private var memoryCard: some View {
        SettingsCard(
            title: "Память",
            icon: "memorychip",
            subtitle: "≈ \(size(estimatedTotalBytes))"
        ) {
            memoryBar

            if let memoryWarning {
                Label(memoryWarning, systemImage: "exclamationmark.triangle")
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LAMDivider()

            HStack(alignment: .center, spacing: 8) {
                Text("Применяется к следующему ответу")
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Button("Сбросить") {
                    resetSettings()
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                .disabled(!isCustomized)
                .help("Вернуть параметры по умолчанию, сохранив системный промпт")
            }
        }
    }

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
                Text("Веса и KV-кэш")
                    .font(.system(.footnote))
                    .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                Text(
                    "\(Int((usedShare * 100).rounded()))% из \(size(physicalMemory))"
                )
                .font(.system(.footnote, design: .monospaced, weight: .medium))
                .foregroundStyle(usedShare > 0.5 ? LAMColor.warning : LAMColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }

            GeometryReader { proxy in
                let width = proxy.size.width

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LAMColor.surfaceMuted)

                    Capsule()
                        .fill(LAMColor.signal)
                        .frame(width: max(0, width * weightsShare))

                    Capsule()
                        .fill(LAMColor.signal.opacity(0.35))
                        .frame(width: max(0, width * kvShare))
                        .offset(x: width * weightsShare)
                }
                .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                .clipShape(Capsule())
            }
            .frame(height: 8)

            HStack(spacing: 14) {
                legend(
                    title: "Веса",
                    value: weightsBytes,
                    color: LAMColor.signal
                )
                legend(
                    title: "KV-кэш ≈",
                    value: draft.estimatedKVCacheBytes,
                    color: LAMColor.signal.opacity(0.35)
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

            Text(size(value))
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
        if draft.temperature < 0.35 { return "почти без вариативности" }
        if draft.temperature < 0.8 { return "умеренное разнообразие" }
        if draft.temperature < 1.3 { return "заметное разнообразие" }
        return "сильная случайность"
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
                "Веса и KV-кэш ≈ \(size(total)) — больше половины памяти устройства (\(size(physical))). Приложение может быть остановлено системой."
        }
        if draft.estimatedKVCacheBytes > 1_500_000_000 {
            return
                "KV-кэш займёт примерно \(size(draft.estimatedKVCacheBytes)) — на телефоне это может закончиться нехваткой памяти."
        }
        return nil
    }

    private func size(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: Int64(bytes))
    }
}

// MARK: - Stepper row

/// Integer control with the same visual weight as `SliderRow`: label and hint
/// on one column, a compact minus/value/plus capsule on the other.
private struct GenerationStepRow: View {
    let title: String
    let hint: String
    let valueText: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Text(title)
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Spacer(minLength: 8)

                stepper
            }

            Text(hint)
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 1)
    }

    private var stepper: some View {
        HStack(spacing: 0) {
            stepButton(
                symbol: "minus",
                enabled: value > range.lowerBound
            ) {
                value = max(range.lowerBound, value - step)
            }

            Text(valueText)
                .font(.system(.caption, design: .monospaced, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .frame(minWidth: 54)

            stepButton(
                symbol: "plus",
                enabled: value < range.upperBound
            ) {
                value = min(range.upperBound, value + step)
            }
        }
        .background(LAMColor.surfaceMuted, in: Capsule())
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
        .fixedSize()
    }

    private func stepButton(
        symbol: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(enabled ? LAMColor.textPrimary : LAMColor.textTertiary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(symbol == "minus" ? "Уменьшить" : "Увеличить")
    }
}
