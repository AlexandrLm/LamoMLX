import SwiftUI

/// A border in the transcript: the model no longer reads the messages above it
/// word for word, only their summary, which can be opened and read.
struct ContextBoundaryRow: View {
    let summary: String?
    let hiddenCount: Int

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(LAMColor.border)
                        .frame(height: LAMStroke.hairline)

                    Image(systemName: "text.line.first.and.arrowtriangle.forward")
                        .font(LAMFont.icon(.small))

                    Text(caption)
                        .font(LAMFont.caption)
                        .fixedSize()

                    if summary != nil {
                        LAMDisclosureIndicator(isExpanded: isExpanded)
                    }

                    Rectangle()
                        .fill(LAMColor.border)
                        .frame(height: LAMStroke.hairline)
                }
                .foregroundStyle(LAMColor.textTertiary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(summary == nil)
            .accessibilityLabel(caption)
            .accessibilityHint(
                summary == nil ? "" : String(localized: "Показать пересказ начала разговора"))

            if isExpanded, let summary {
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "Что модель помнит о начале разговора"))
                        .font(LAMFont.label)
                        .foregroundStyle(LAMColor.textPrimary)
                    Text(summary)
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lamPanel(fill: LAMColor.surface)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .lamAnimation(LAMMotion.fade, value: isExpanded)
    }

    private var caption: String {
        summary == nil
            ? String(localized: "Модель не видит \(hiddenCount) сообщ. выше")
            : String(localized: "Модель помнит \(hiddenCount) сообщ. выше в пересказе")
    }
}

/// Feeds the strip from the open chat. Until the engine has counted the tokens
/// the fill is an estimate over the whole transcript, so it is made when a turn
/// starts or ends and not on every piece of an answer.
struct ChatContextStrip: View {
    let model: ChatModel

    @State private var estimatedFill = 0.0
    @State private var summarizedCount = 0

    private struct EstimateKey: Equatable {
        let conversationID: UUID?
        let isGenerating: Bool
        let window: Int
        let startID: UUID?
    }

    var body: some View {
        ComposerContextStrip(
            isEditing: model.editingMessageID != nil,
            fill: model.measuredContextFill ?? estimatedFill,
            contextTokens: model.settings.contextTokens,
            summarizedCount: summarizedCount,
            onCancelEditing: { model.cancelEditing() }
        )
        .onChange(
            of: EstimateKey(
                conversationID: model.currentConversationID,
                isGenerating: model.isGenerating,
                window: model.settings.contextTokens,
                startID: model.contextStartID),
            initial: true
        ) {
            estimatedFill = model.contextFill
            summarizedCount = model.summarizedMessageCount
        }
    }
}

/// A thin line above the input: message editing, or how full the context
/// window is. It takes no space while the window is less than half full and
/// nothing is being edited.
struct ComposerContextStrip: View {
    let isEditing: Bool
    let fill: Double
    let contextTokens: Int
    let summarizedCount: Int
    let onCancelEditing: () -> Void

    @State private var showsInfo = false

    private var showsMeter: Bool { fill >= 0.5 || summarizedCount > 0 }

    var body: some View {
        Group {
            if isEditing {
                editingRow
            } else if showsMeter {
                meterRow
            }
        }
        .lamAnimation(LAMMotion.fade, value: isEditing)
        .lamAnimation(LAMMotion.fade, value: showsMeter)
    }

    private var editingRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil")
                .font(LAMFont.icon(.regular, .semibold))
                .foregroundStyle(LAMColor.accent)
            Text(String(localized: "Изменение сообщения: ответы после него будут заменены"))
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 6)
            Button(String(localized: "Отмена"), action: onCancelEditing)
                .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                .keyboardShortcut(.cancelAction)
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var tint: Color {
        fill >= ChatContextPlanner.compactionThreshold ? LAMColor.warning : LAMColor.textTertiary
    }

    private var meterRow: some View {
        Button {
            showsInfo = true
        } label: {
            HStack(spacing: 8) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(LAMColor.border)
                        Capsule().fill(tint)
                            .frame(width: max(3, proxy.size.width * min(1, fill)))
                    }
                }
                .frame(width: 54, height: 3)

                Text(
                    String(
                        localized:
                            "Контекст \(Int((fill * 100).rounded()))% из \(contextTokens / 1024)K"))
                    .font(LAMFont.caption)
                    .foregroundStyle(tint)

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            String(localized: "Контекст заполнен на \(Int((fill * 100).rounded())) процентов"))
        .popover(isPresented: $showsInfo) {
            Text(infoText)
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(idealWidth: 300)
                .padding(16)
                .presentationCompactAdaptation(.popover)
        }
        .transition(.opacity)
    }

    private var infoText: String {
        String(
            localized:
                "Сколько окна модели занимает этот разговор. Когда окно почти заполнено, самые ранние сообщения заменяются кратким пересказом: модель помнит суть, а системный промпт не вытесняется. Окно можно увеличить в «Настройки → Генерация», если хватает памяти."
        )
    }
}
