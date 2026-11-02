import MLX
import SwiftUI

#if canImport(Darwin)
    import Darwin
#endif

/// Read-only dashboard with the model geometry, MLX/device memory and the
/// current conversation's context estimate.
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
                    VStack(spacing: 16) {
                        modelCard
                        memoryCard(snapshot: snapshot, footprint: footprint)
                        energyCard(snapshot: energy, turnEnergy: model.lastTurnEnergy)
                        conversationCard
                        systemFooter
                        footnote
                    }
                    .padding(20)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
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

    // MARK: - Model

    private var modelCard: some View {
        MetricsCard(title: "Модель") {
            MetricRow(label: "Состояние", value: phaseLabel)
            MetricRow(label: "Параметры", value: "1,73 млрд")
            MetricRow(label: "Веса", value: Self.size(model.variant.weightsBytes))
            MetricRow(
                label: "Формат",
                value: "\(model.variant.bits)-bit · \(ModelGeometry.layerCount) слоя"
            )
            MetricRow(
                label: "Контекст, токенов",
                value: model.settings.contextTokens.formatted()
            )
            MetricRow(
                label: "KV-кэш",
                value:
                    "\(Self.size(ModelGeometry.kvBytesPerToken))/токен · до \(Self.size(ModelGeometry.kvCacheBytes(contextTokens: model.settings.contextTokens)))"
            )
        }
    }

    private var phaseLabel: String {
        switch model.phase {
        case .idle:
            "Не загружена"
        case .downloading(let progress):
            "Скачивание \(Int(progress * 100))%"
        case .loading:
            "Загрузка в память"
        case .failed:
            "Ошибка загрузки"
        case .ready:
            model.isGenerating ? "Генерирует ответ" : "Готова"
        }
    }

    // MARK: - Memory

    private func memoryCard(snapshot: Memory.Snapshot?, footprint: Int) -> some View {
        MetricsCard(title: "Память") {
            if let snapshot {
                MetricRow(label: "MLX активные", value: Self.size(snapshot.activeMemory))
                MetricRow(
                    label: "MLX пул",
                    value: "\(Self.size(snapshot.cacheMemory)) / \(Self.size(Memory.cacheLimit))"
                )
                MetricRow(label: "Пик MLX", value: Self.size(snapshot.peakMemory))
                MetricRow(label: "Лимит MLX", value: Self.size(Memory.memoryLimit))
            } else {
                MetricRow(label: "MLX", value: "Не загружен")
            }

            MetricRow(label: "Процесс", value: Self.size(footprint))
            MetricRow(
                label: "RAM всего",
                value: Self.size(Int(ProcessInfo.processInfo.physicalMemory))
            )
        }
    }

    // MARK: - Energy

    private func energyCard(snapshot: EnergySnapshot, turnEnergy: TurnEnergy?) -> some View {
        MetricsCard(title: "Энергия") {
            MetricRow(
                label: "Процесс, с запуска",
                value: Self.energyLabel(
                    snapshot.processEnergyNanojoules.map { Double($0) / 1_000_000_000 })
            )
            MetricRow(label: "Последний ответ", value: Self.energyLabel(turnEnergy?.joules))

            #if os(iOS)
                MetricRow(label: "Батарея", value: Self.batteryLabel(snapshot.batteryLevel))
                MetricRow(
                    label: "Батарея за ответ",
                    value: Self.batteryDeltaLabel(turnEnergy?.batteryDeltaPoints)
                )
            #endif

            MetricRow(label: "Нагрев", value: Self.thermalLabel(snapshot.thermalState))
        }
    }

    // MARK: - Conversation

    private var conversationCard: some View {
        MetricsCard(title: "Диалог") {
            MetricRow(label: "Сообщений", value: model.messages.count.formatted())
            MetricRow(label: "Символов", value: textCharacterCount.formatted())
            contextRow
            MetricRow(label: "KV-кэш", value: "≈ \(Self.size(estimatedKVCacheBytes))")
            MetricRow(label: "Скорость", value: speedLabel)
        }
    }

    private var contextRow: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("Контекст, токенов")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("≈ \(estimatedTokens.formatted()) / \(contextLimit.formatted())")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
            }

            ProgressView(
                value: min(Double(estimatedTokens), Double(contextLimit)),
                total: Double(contextLimit)
            )
            .tint(.accentColor)
        }
    }

    private var textCharacterCount: Int {
        model.messages.reduce(0) { $0 + $1.text.count }
    }

    /// Rough estimate: the model's tokenizer needs ~3 characters per token for
    /// mixed Russian and English text.
    private var estimatedTokens: Int {
        (ChatModel.systemPrompt.count + textCharacterCount) / 3
    }

    private var contextLimit: Int {
        model.settings.contextTokens
    }

    private var estimatedKVCacheBytes: Int {
        ModelGeometry.kvCacheBytes(contextTokens: min(estimatedTokens, contextLimit))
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
        HStack(spacing: 14) {
            Label(
                Self.thermalLabel(ProcessInfo.processInfo.thermalState),
                systemImage: "thermometer.medium"
            )

            Spacer(minLength: 8)

            Label(
                ProcessInfo.processInfo.isLowPowerModeEnabled
                    ? "Экономия энергии" : "Обычный режим",
                systemImage: "bolt"
            )
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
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

    // MARK: - Helpers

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

private struct MetricsCard<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.subheadline.weight(.semibold))

            VStack(spacing: 12) {
                content
            }
        }
        .padding(18)
        .background(
            Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05))
        )
    }
}

private struct MetricRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            Text(value)
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
