import SwiftUI

/// Sampling, output length and context budget for the next answers.
struct SettingsGenerationView: View {
    @Binding var draft: GenerationSettings
    let weightsBytes: Int

    var body: some View {
        SettingsScreen(title: "Генерация") {
            SettingsCard(
                title: "Параметры",
                icon: "slider.horizontal.3",
                subtitle: "\(draft.contextTokens / 1024)K контекст"
            ) {
                CardSectionLabel(title: "Сэмплинг")

                SliderRow(
                    title: "Температура",
                    valueText: decimal(draft.temperature),
                    value: temperatureBinding,
                    range: 0...2,
                    step: 0.05
                )

                Stepper(value: $draft.topK, in: 0...100, step: 10) {
                    settingValueRow("Top-k", value: "\(draft.topK)")
                }

                SliderRow(
                    title: "Top-p",
                    valueText: decimal(draft.topP),
                    value: topPBinding,
                    range: 0.1...1,
                    step: 0.05
                )

                SliderRow(
                    title: "Штраф за повторы",
                    valueText: decimal(draft.repetitionPenalty),
                    value: repetitionBinding,
                    range: 1...1.5,
                    step: 0.05
                )

                LAMDivider()
                    .padding(.vertical, 6)

                CardSectionLabel(title: "Ответ")

                Stepper(
                    value: $draft.maxTokens,
                    in: 128...GenerationSettings.maxOutputTokens(for: draft.contextTokens),
                    step: 128
                ) {
                    settingValueRow(
                        "Максимум ответа",
                        value: "\(draft.maxTokens.formatted()) токенов"
                    )
                }

                HStack {
                    Text("Контекст")
                    Spacer(minLength: 8)
                    Picker(
                        "Контекст",
                        selection: Binding(
                            get: { draft.contextTokens },
                            set: { tokens in
                                draft.contextTokens = tokens
                                draft.maxTokens = min(
                                    draft.maxTokens,
                                    GenerationSettings.maxOutputTokens(for: tokens))
                            }
                        )
                    ) {
                        ForEach(contextOptions, id: \.self) { tokens in
                            Text(contextLabel(tokens)).tag(tokens)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }

                LAMDivider()
                    .padding(.vertical, 6)

                HStack(spacing: 8) {
                    Label(
                        "KV-кэш ≈ \(size(draft.estimatedKVCacheBytes))",
                        systemImage: "memorychip"
                    )
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textSecondary)

                    Spacer(minLength: 8)

                    Button("Сбросить") {
                        var reset = GenerationSettings.defaults
                        reset.systemPrompt = draft.systemPrompt
                        draft = reset
                    }
                    .font(LAMFont.label(11))
                }

                if let memoryWarning {
                    Label(memoryWarning, systemImage: "exclamationmark")
                        .font(LAMFont.mono(10))
                        .foregroundStyle(LAMColor.warning)
                }
            }
        }
    }

    private func settingValueRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .font(LAMFont.body(14))
    }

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

    private func decimal(_ value: Float) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1)))
    }

    private var contextOptions: [Int] {
        #if os(iOS)
            // 131K/262K KV-cache does not fit phones or most iPads.
            return GenerationSettings.contextOptions.filter { $0 <= 65_536 }
        #else
            return GenerationSettings.contextOptions
        #endif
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

    private func contextLabel(_ tokens: Int) -> String {
        "\(tokens / 1024)K токенов"
    }

    private func size(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: Int64(bytes))
    }
}
