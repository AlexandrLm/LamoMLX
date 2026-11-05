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

                Text("KV ≈ \(size(draft.estimatedKVCacheBytes))")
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

                Text("≈ \(size(estimatedTotalBytes))")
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
                            "\(usedShare.formatted(.percent.precision(.fractionLength(0)))) из \(size(physicalMemory))"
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
                String(localized: "Веса и KV-кэш ≈ \(size(total)) — больше половины памяти устройства (\(size(physical))). Приложение может быть остановлено системой.")
        }
        if draft.estimatedKVCacheBytes > 1_500_000_000 {
            return
                String(localized: "KV-кэш займёт примерно \(size(draft.estimatedKVCacheBytes)) — на телефоне это может закончиться нехваткой памяти.")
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

// MARK: - Sampling profile

/// Three starting points for the sampling controls. A profile only touches
/// temperature, top-p and top-k; output and context limits are left alone.
private enum GenerationCharacter: String, CaseIterable, Identifiable {
    case precise
    case balanced
    case creative

    var id: String { rawValue }

    var title: String {
        switch self {
        case .precise:
            return String(localized: "Точно")
        case .balanced:
            return String(localized: "Баланс")
        case .creative:
            return String(localized: "Свободно")
        }
    }

    var detail: String {
        switch self {
        case .precise:
            return String(localized: "факты · код")
        case .balanced:
            return String(localized: "диалог")
        case .creative:
            return String(localized: "идеи · тексты")
        }
    }

    var icon: String {
        switch self {
        case .precise:
            return "scope"
        case .balanced:
            return "dial.medium"
        case .creative:
            return "sparkles"
        }
    }

    var temperature: Float {
        switch self {
        case .precise:
            return 0.1
        case .balanced:
            return 0.5
        case .creative:
            return 1.0
        }
    }

    var topP: Float {
        switch self {
        case .precise:
            return 1.0
        case .balanced:
            return 0.95
        case .creative:
            return 0.95
        }
    }

    var topK: Int {
        switch self {
        case .precise:
            return 50
        case .balanced:
            return 50
        case .creative:
            return 80
        }
    }

    func matches(_ settings: GenerationSettings) -> Bool {
        abs(settings.temperature - temperature) < 0.0001
            && abs(settings.topP - topP) < 0.0001
            && settings.topK == topK
    }
}

// MARK: - Sampling shape

/// A schematic distribution of the next-token candidates. Temperature changes
/// how flat the bars are, while top-k and top-p decide how much of the tail
/// survives. It is illustrative, not a readout from the loaded model.
private struct SamplingDistribution {
    struct Bar: Identifiable {
        let id: Int
        let fraction: CGFloat
        let isRetained: Bool
    }

    let bars: [Bar]
    let retainedCount: Int
    let candidateCount: Int
    let title: String

    init(temperature: Float, topP: Float, topK: Int) {
        let count = 24
        let temp = max(Double(temperature), 0.1)
        let weights = (0..<count).map { index in
            exp(-Double(index) * 0.22 / temp)
        }
        let total = weights.reduce(0, +)
        let probabilities = weights.map { $0 / total }

        let kLimit = topK > 0 ? min(topK, count) : count
        var cumulative = 0.0
        var nucleusLimit = kLimit
        for index in 0..<kLimit {
            cumulative += probabilities[index]
            if cumulative >= Double(topP) {
                nucleusLimit = index + 1
                break
            }
        }

        let retained = max(1, min(kLimit, nucleusLimit))
        let maxProbability = probabilities.max() ?? 1

        self.bars = probabilities.enumerated().map { index, probability in
            Bar(
                id: index,
                fraction: CGFloat(probability / maxProbability),
                isRetained: index < retained
            )
        }
        self.retainedCount = retained
        self.candidateCount = count

        if temperature < 0.35 {
            self.title = String(localized: "Почти без случайности")
        } else if temperature < 0.8 {
            self.title = String(localized: "Умеренная свобода")
        } else if temperature < 1.3 {
            self.title = String(localized: "Свободный выбор")
        } else {
            self.title = String(localized: "Максимальная свобода")
        }
    }
}

private struct SamplingShapeView: View {
    let temperature: Float
    let topP: Float
    let topK: Int

    private var distribution: SamplingDistribution {
        SamplingDistribution(
            temperature: temperature,
            topP: topP,
            topK: topK
        )
    }

    private var signature: String {
        "\(temperature)-\(topP)-\(topK)"
    }

    var body: some View {
        let data = distribution

        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    CardSectionLabel(title: String(localized: "Форма выборки"))

                    Text(data.title)
                        .font(.system(.footnote, weight: .medium))
                        .foregroundStyle(LAMColor.textPrimary)
                }

                Spacer(minLength: 8)

                Text("\(data.retainedCount)/\(data.candidateCount)")
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LAMColor.surfaceMuted, in: Capsule())
                    .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                    .fixedSize()
            }

            HStack(alignment: .bottom, spacing: 3) {
                ForEach(data.bars) { bar in
                    Capsule()
                        .fill(
                            bar.isRetained
                                ? LAMColor.accent
                                : LAMColor.textTertiary.opacity(0.45)
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: max(3, 30 * bar.fraction))
                }
            }
            .frame(height: 32, alignment: .bottom)
            .animation(.easeOut(duration: 0.22), value: signature)

            HStack(spacing: 12) {
                legendItem(color: LAMColor.accent, text: String(localized: "в выборке"))
                legendItem(
                    color: LAMColor.textTertiary.opacity(0.45),
                    text: String(localized: "отсечено")
                )

                Spacer(minLength: 0)

                Text(String(localized: "схема"))
                    .font(LAMFont.mono(8.5))
                    .foregroundStyle(LAMColor.textTertiary)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LAMColor.surfaceMuted.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Форма выборки"))
        .accessibilityValue(
            String(localized: "\(data.title). \(data.retainedCount) из \(data.candidateCount) вариантов проходят фильтры.")
        )
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)

            Text(text)
                .font(LAMFont.mono(8.5))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
        }
    }
}

// MARK: - Stepper row

/// Integer control with the same visual weight as `SliderRow`: label and hint
/// on one column, a compact minus/value/plus capsule on the other.
private struct GenerationStepRow: View {
    let title: String
    let help: SettingsHelp?
    let valueText: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    var icon: String?
    var isDefault = true
    var onReset: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(LAMColor.textSecondary)
                        .frame(width: 16)
                }

                Text(title)
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                if let help {
                    SettingsInfoButton(help: help, side: 16)
                }

                Spacer(minLength: 8)

                if !isDefault, let onReset {
                    Button(action: onReset) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(LAMColor.textTertiary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Вернуть значение по умолчанию"))
                    .accessibilityLabel(String(localized: "Вернуть значение по умолчанию"))
                }

                stepper
            }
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
        .accessibilityLabel(symbol == "minus" ? String(localized: "Уменьшить") : String(localized: "Увеличить"))
    }
}

// MARK: - Editable token field

/// Token budget that can be typed directly or stepped. The field keeps its own
/// draft text so a partly typed number never reaches the binding; commit
/// clamps it to the current context window.
private struct GenerationTokenField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            stepButton(symbol: "minus", enabled: value > range.lowerBound) {
                set(value - step)
            }

            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(.caption, design: .monospaced, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .frame(minWidth: 64)
                .focused($isFocused)
                #if os(iOS)
                    .keyboardType(.numberPad)
                #endif
                .onSubmit { commit() }
                .onChange(of: isFocused) { _, focused in
                    if !focused { commit() }
                }
                .onChange(of: value) { _, newValue in
                    text = newValue.formatted()
                }
                .onAppear { text = value.formatted() }
                .accessibilityLabel(String(localized: "Максимум ответа, токенов"))

            stepButton(symbol: "plus", enabled: value < range.upperBound) {
                set(value + step)
            }
        }
        .padding(.horizontal, 2)
        .background(LAMColor.surfaceMuted, in: Capsule())
        .overlay(
            Capsule().strokeBorder(
                isFocused ? LAMColor.borderStrong : LAMColor.border,
                lineWidth: isFocused ? 1 : 0.75
            )
        )
        .fixedSize()
        #if os(iOS)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()

                    Button(String(localized: "Готово")) {
                        isFocused = false
                    }
                    .font(.system(.footnote, weight: .medium))
                }
            }
        #endif
    }

    private func set(_ newValue: Int) {
        value = min(max(newValue, range.lowerBound), range.upperBound)
        text = value.formatted()
    }

    private func commit() {
        guard let parsed = Int(text.filter(\.isNumber)) else {
            text = value.formatted()
            return
        }
        set(parsed)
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
        .accessibilityLabel(symbol == "minus" ? String(localized: "Уменьшить") : String(localized: "Увеличить"))
    }
}
