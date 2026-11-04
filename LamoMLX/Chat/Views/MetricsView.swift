import MLX
import SwiftUI

#if canImport(Darwin)
    import Darwin
#endif

/// Read-only dashboard. The overview answers the four questions users ask most
/// often — memory, context, speed and cache — and the cards below add detail
/// without turning the screen into a wall of numbers.
struct MetricsView: View {
    let model: ChatModel

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let snapshot = model.isReady ? Memory.snapshot() : nil
                let footprint = Self.processFootprint()
                let energy = EnergyProbe.snapshot()

                ScrollView {
                    VStack(spacing: 12) {
                        header
                        summaryCard(snapshot: snapshot)
                        memoryCard(snapshot: snapshot, footprint: footprint)
                        energyCard(snapshot: energy, turnEnergy: model.lastTurnEnergy)
                        conversationCard
                        footnote
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 620)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
                .background(Color.screenBackground.ignoresSafeArea())
            }
            .navigationTitle("Показатели")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                #if os(iOS)
                    .toolbarBackground(LAMColor.background, for: .navigationBar)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") {
                            dismiss()
                        }
                        .font(LAMFont.label(13))
                        .tint(LAMColor.textPrimary)
                    }
                }
        }
        #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(LAMColor.background)
        #endif
    }

    // MARK: - Header

    private var header: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 12) {
                    LAMIconTile(systemName: "cpu", side: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.variant.title)
                            .font(LAMFont.label(15))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Text(
                            "\(ModelGeometry.layerCount) СЛОЯ · \(Self.size(model.variant.weightsBytes)) ВЕСОВ"
                        )
                        .font(LAMFont.micro(9.5))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    phasePill
                }

                HStack(spacing: 6) {
                    chip("Контекст \(contextLimit / 1024)K", icon: "text.alignleft")
                    chip(Self.thermalLabel(ProcessInfo.processInfo.thermalState), icon: "thermometer.medium")

                    if ProcessInfo.processInfo.isLowPowerModeEnabled {
                        chip("Экономия", icon: "bolt.slash")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
        }
    }

    private var phaseLabel: String {
        switch model.phase {
        case .idle:
            "Не загружена"
        case .downloading(let progress):
            "Скачивание \(Int(progress * 100))%"
        case .loading:
            "Загрузка"
        case .failed:
            "Ошибка"
        case .ready:
            model.isGenerating ? "Отвечает" : "Готова"
        }
    }

    private var phaseFill: Color {
        switch model.phase {
        case .ready:
            LAMColor.signal
        case .failed:
            LAMColor.danger.opacity(0.12)
        default:
            LAMColor.surfaceMuted
        }
    }

    private var phaseText: Color {
        switch model.phase {
        case .ready:
            LAMColor.onSignal
        case .failed:
            LAMColor.danger
        default:
            LAMColor.textSecondary
        }
    }

    private var phaseDot: Color {
        switch model.phase {
        case .ready:
            LAMColor.onSignal
        case .failed:
            LAMColor.danger
        default:
            LAMColor.textTertiary
        }
    }

    private var phasePill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(phaseDot)
                .frame(width: 4, height: 4)

            Text(phaseLabel)
                .font(LAMFont.micro(9.5))
                .tracking(0.8)
                .textCase(.uppercase)
                .lineLimit(1)
        }
        .foregroundStyle(phaseText)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(phaseFill, in: Capsule())
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
    }

    private func chip(_ title: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .medium))
            Text(title)
                .font(LAMFont.micro(9.5))
        }
        .foregroundStyle(LAMColor.textSecondary)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
    }

    // MARK: - Overview

    private func summaryCard(snapshot: Memory.Snapshot?) -> some View {
        let fraction = contextFraction
        let contextTint: Color =
            fraction > 0.85
            ? LAMColor.danger
            : fraction > 0.65 ? LAMColor.warning : LAMColor.signal
        let speed = speedValue

        return MetricsCard(title: "Сейчас", icon: "gauge.with.dots.needle.50percent") {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 18, alignment: .leading),
                    GridItem(.flexible(), spacing: 18, alignment: .leading),
                ],
                alignment: .leading,
                spacing: 18
            ) {
                MetricTile(
                    title: "Память MLX",
                    value: snapshot.map { Self.size($0.activeMemory) } ?? "—",
                    icon: "memorychip",
                    detail: snapshot.map { "пик \(Self.size($0.peakMemory))" }
                        ?? "модель не загружена"
                )

                MetricTile(
                    title: "Контекст",
                    value: estimatedTokens.formatted(),
                    icon: "text.alignleft",
                    detail: "из \(contextLimit.formatted()) · \(contextPercent)%",
                    tint: contextTint,
                    progress: fraction
                )

                MetricTile(
                    title: "Скорость",
                    value: speed ?? "—",
                    icon: "speedometer",
                    unit: speed == nil ? nil : "ток/с",
                    detail: "последний ответ"
                )

                MetricTile(
                    title: "KV-кэш",
                    value: "≈ \(Self.size(estimatedKVCacheBytes))",
                    icon: "internaldrive",
                    detail: "до \(Self.size(maxKVCacheBytes))"
                )
            }
        }
    }

    // MARK: - Memory

    private func memoryCard(snapshot: Memory.Snapshot?, footprint: Int) -> some View {
        MetricsCard(title: "Память", icon: "memorychip") {
            if let snapshot {
                MetricRow(
                    label: "Пул MLX",
                    value: "\(Self.size(snapshot.cacheMemory)) / \(Self.size(Memory.cacheLimit))"
                )
                MetricRow(label: "Пик MLX", value: Self.size(snapshot.peakMemory))
                MetricRow(label: "Лимит MLX", value: Self.size(Memory.memoryLimit))
            } else {
                MetricRow(label: "MLX", value: "Не загружен")
            }

            LAMDivider()
                .padding(.vertical, 2)

            MetricRow(label: "Процесс", value: Self.size(footprint))
            MetricRow(
                label: "RAM всего",
                value: Self.size(Int(ProcessInfo.processInfo.physicalMemory))
            )
        }
    }

    // MARK: - Energy

    private func energyCard(snapshot: EnergySnapshot, turnEnergy: TurnEnergy?) -> some View {
        MetricsCard(title: "Энергия", icon: "bolt.fill") {
            MetricRow(
                label: "За последний ответ",
                value: Self.energyLabel(turnEnergy?.joules)
            )
            MetricRow(
                label: "С запуска",
                value: Self.energyLabel(
                    snapshot.processEnergyNanojoules.map { Double($0) / 1_000_000_000 }
                )
            )

            #if os(iOS)
                MetricRow(label: "Батарея", value: Self.batteryLabel(snapshot.batteryLevel))
                MetricRow(
                    label: "Батарея за ответ",
                    value: Self.batteryDeltaLabel(turnEnergy?.batteryDeltaPoints)
                )
            #endif

            Text("Включает время сетевых инструментов и ожидание страниц.")
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Conversation

    private var conversationCard: some View {
        MetricsCard(title: "Диалог", icon: "bubble.left.and.bubble.right") {
            MetricRow(label: "Сообщений", value: model.messages.count.formatted())
            MetricRow(label: "Символов", value: textCharacterCount.formatted())
            MetricRow(label: "Токенов ≈", value: estimatedTokens.formatted())
            if lastTurnTokens > 0 {
                MetricRow(
                    label: "Последний ответ ≈", value: lastTurnTokens.formatted())
            }
            if generatedTokenCount > 0 {
                MetricRow(label: "Сгенерировано", value: generatedTokenCount.formatted())
            }
            MetricRow(
                label: "Системный промт",
                value: "\(promptCharacterCount.formatted()) символов"
            )
        }
    }

    private var textCharacterCount: Int {
        model.messages.reduce(0) { $0 + $1.text.count + $1.reasoning.count }
    }

    /// Reasoning is part of the context too, even though it is not replayed.
    private var lastTurnTokens: Int {
        guard let last = model.messages.last else { return 0 }
        return (last.text.count + last.reasoning.count) / 3
    }

    /// Actual generated tokens summed over the turns that reported them.
    private var generatedTokenCount: Int {
        model.messages.compactMap(\.generatedTokens).reduce(0, +)
    }

    private var promptCharacterCount: Int {
        model.settings.effectiveSystemPrompt?.count ?? 0
    }

    /// Rough estimate: the tokenizer needs ~3 characters per token for mixed
    /// Russian and English text.
    private var estimatedTokens: Int {
        (promptCharacterCount + textCharacterCount) / 3
    }

    private var contextLimit: Int {
        model.settings.contextTokens
    }

    private var contextFraction: Double {
        min(1, Double(estimatedTokens) / Double(max(contextLimit, 1)))
    }

    private var contextPercent: Int {
        Int((contextFraction * 100).rounded())
    }

    private var estimatedKVCacheBytes: Int {
        ModelGeometry.kvCacheBytes(contextTokens: min(estimatedTokens, contextLimit))
    }

    private var maxKVCacheBytes: Int {
        ModelGeometry.kvCacheBytes(contextTokens: contextLimit)
    }

    private var speedValue: String? {
        guard
            let speed = model.messages.last(where: { $0.tokensPerSecond != nil })?
                .tokensPerSecond
        else { return nil }
        return speed.formatted(.number.precision(.fractionLength(1)))
    }

    // MARK: - Footer

    private var footnote: some View {
        Text(
            "Токены и KV-кэш — оценка по конфигурации модели. Энергия — системный счётчик Darwin; если он недоступен, остаются батарея и нагрев."
        )
        .font(LAMFont.mono(9.5))
        .foregroundStyle(LAMColor.textTertiary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.top, 2)
    }

    // MARK: - Formatting

    private static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "Норма"
        case .fair: "Тепло"
        case .serious: "Горячо"
        case .critical: "Перегрев"
        @unknown default: "—"
        }
    }

    private static func energyLabel(_ joules: Double?) -> String {
        guard let joules, joules.isFinite, joules >= 0 else { return "—" }
        if joules < 1 {
            let millijoules = joules * 1000
            return millijoules < 1 ? "<1 мДж" : "\(Int(millijoules.rounded())) мДж"
        }
        return "\(joules.formatted(.number.precision(.fractionLength(joules < 10 ? 2 : 1)))) Дж"
    }

    private static func batteryLabel(_ level: Double?) -> String {
        guard let level, level >= 0 else { return "—" }
        return "\(Int((level * 100).rounded()))%"
    }

    private static func batteryDeltaLabel(_ delta: Double?) -> String {
        guard let delta, delta.isFinite else { return "—" }
        guard abs(delta) >= 0.5 else { return "без изменений" }
        let points = abs(delta).formatted(.number.precision(.fractionLength(0)))
        return "\(delta < 0 ? "−" : "+")\(points)%"
    }

    private static func size(_ bytes: Int) -> String {
        guard bytes > 0 else { return "—" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: Int64(bytes))
    }

    /// Resident memory of this process (not the whole system).
    private static func processFootprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}
