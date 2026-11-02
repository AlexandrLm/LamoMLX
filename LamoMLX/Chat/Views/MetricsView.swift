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

                ScrollView {
                    VStack(spacing: 16) {
                        modelCard
                        memoryCard(snapshot: snapshot, footprint: footprint)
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
                value: "\(model.variant.bits)-bit · \(ModelFacts.layerCount) слоя"
            )
            MetricRow(
                label: "Контекст, токенов",
                value: ModelCatalog.maxContextTokens.formatted()
            )
            MetricRow(
                label: "KV-кэш",
                value:
                    "\(Self.size(ModelFacts.kvBytesPerToken))/токен · до \(Self.size(ModelFacts.maxKVCacheBytes))"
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
                Text("≈ \(estimatedTokens.formatted()) / \(ModelCatalog.maxContextTokens.formatted())")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
            }

            ProgressView(
                value: min(Double(estimatedTokens), Double(ModelCatalog.maxContextTokens)),
                total: Double(ModelCatalog.maxContextTokens)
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

    private var estimatedKVCacheBytes: Int {
        let tokens = min(estimatedTokens, ModelCatalog.maxContextTokens)
        let slidingTokens = min(tokens, ModelFacts.slidingWindow)
        return (ModelFacts.fullAttentionLayers * tokens
            + ModelFacts.slidingAttentionLayers * slidingTokens)
            * ModelFacts.kvBytesPerTokenPerLayer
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
            Label(Self.thermalLabel, systemImage: "thermometer.medium")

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
        Text(
            "Токены и KV-кэш — оценки по конфигурации модели (fp16). Обновляется каждую секунду."
        )
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
    }

    private static var thermalLabel: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "Норма"
        case .fair: "Тепло"
        case .serious: "Горячо"
        case .critical: "Перегрев"
        @unknown default: "—"
        }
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

/// Geometry of the loaded checkpoint, used for the KV-cache estimate.
private enum ModelFacts {
    static let layerCount = 24

    /// 6 full-attention layers plus 5 sliding-window layers.
    static let fullAttentionLayers = 6
    static let slidingAttentionLayers = 5
    static let slidingWindow = 256
    static let kvHeads = 4
    static let headDim = 128

    static var kvBytesPerTokenPerLayer: Int {
        2 * kvHeads * headDim * 2
    }

    static var kvBytesPerToken: Int {
        kvBytesPerTokenPerLayer * (fullAttentionLayers + slidingAttentionLayers)
    }

    static var maxKVCacheBytes: Int {
        fullAttentionLayers * ModelCatalog.maxContextTokens * kvBytesPerTokenPerLayer
            + slidingAttentionLayers * slidingWindow * kvBytesPerTokenPerLayer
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
