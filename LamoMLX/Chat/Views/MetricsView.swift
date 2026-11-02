import MLX
import SwiftUI

#if canImport(Darwin)
    import Darwin
#endif

/// Read-only dashboard. The top answers the four questions users ask most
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
                    VStack(spacing: 14) {
                        modelHeader
                        summaryGrid(snapshot: snapshot)
                        memoryCard(snapshot: snapshot, footprint: footprint)
                        energyCard(snapshot: energy, turnEnergy: model.lastTurnEnergy)
                        conversationCard
                        systemFooter
                        footnote
                    }
                    .padding(20)
                    .frame(maxWidth: 620)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Показатели")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") {
                            dismiss()
                        }
                    }
                }
        }
        #if os(iOS)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        #endif
    }

    // MARK: - Header

    private var modelHeader: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))

                Image(systemName: "cpu")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.tint)
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 4) {
                Text(model.variant.title)
                    .font(.headline)

                Text(
                    "\(ModelGeometry.layerCount) слоя · \(Self.size(model.variant.weightsBytes)) весов"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text(phaseLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(phaseColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(phaseColor.opacity(0.12), in: Capsule())
                .lineLimit(1)
        }
        .padding(18)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05))
        )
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

    private var phaseColor: Color {
        switch model.phase {
        case .idle:
            .secondary
        case .downloading, .loading:
            .orange
        case .failed:
            .red
        case .ready:
            model.isGenerating ? .accentColor : .green
        }
    }

    // MARK: - Overview

    private func summaryGrid(snapshot: Memory.Snapshot?) -> some View {
        let fraction = contextFraction
        let contextTint: Color =
            fraction > 0.85 ? .red : fraction > 0.65 ? .orange : .accentColor

        return LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10),
            ],
            spacing: 10
        ) {
            MetricTile(
                title: "MLX память",
                value: snapshot.map { Self.size($0.activeMemory) } ?? "—",
                icon: "memorychip",
                detail: snapshot.map { "пик \(Self.size($0.peakMemory))" }
                    ?? "модель не загружена"
            )

            MetricTile(
                title: "Контекст",
                value: "\(estimatedTokens.formatted()) / \(contextLimit.formatted())",
                icon: "text.alignleft",
                detail: "\(contextPercent)% использовано",
                tint: contextTint,
                progress: fraction
            )

            MetricTile(
                title: "Скорость",
                value: speedLabel,
                icon: "speedometer",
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

            Divider()
                .opacity(0.45)

            MetricRow(label: "Процесс", value: Self.size(footprint))
            MetricRow(
                label: "RAM всего",
                value: Self.size(Int(ProcessInfo.processInfo.physicalMemory))
            )
        }
    }

    // MARK: - Energy

    private func energyCard(snapshot: EnergySnapshot, turnEnergy: TurnEnergy?) -> some View {
        MetricsCard(
            title: "Энергия",
            icon: "bolt.fill",
            subtitle: Self.thermalLabel(snapshot.thermalState)
        ) {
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
        }
    }

    // MARK: - Conversation

    private var conversationCard: some View {
        MetricsCard(title: "Диалог", icon: "bubble.left.and.bubble.right") {
            MetricRow(label: "Сообщений", value: model.messages.count.formatted())
            MetricRow(label: "Символов", value: textCharacterCount.formatted())
            MetricRow(
                label: "Системный промт",
                value: "\(promptCharacterCount.formatted()) символов"
            )
        }
    }

    private var textCharacterCount: Int {
        model.messages.reduce(0) { $0 + $1.text.count }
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

    private var speedLabel: String {
        guard
            let speed = model.messages.last(where: { $0.tokensPerSecond != nil })?
                .tokensPerSecond
        else { return "—" }
        return "\(speed.formatted(.number.precision(.fractionLength(1)))) ток/с"
    }

    // MARK: - System

    private var systemFooter: some View {
        HStack(spacing: 8) {
            systemPill(
                Self.thermalLabel(ProcessInfo.processInfo.thermalState),
                systemImage: "thermometer.medium"
            )

            systemPill(
                ProcessInfo.processInfo.isLowPowerModeEnabled
                    ? "Экономия энергии" : "Обычный режим",
                systemImage: "bolt"
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func systemPill(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Color.primary.opacity(0.035),
                in: Capsule()
            )
    }

    private var footnote: some View {
        VStack(spacing: 4) {
            Text("Токены и KV-кэш — оценки по конфигурации модели (fp16).")
            Text(
                "Энергия процесса — системный счётчик Darwin. Если он недоступен, остаются батарея и нагрев."
            )
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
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
