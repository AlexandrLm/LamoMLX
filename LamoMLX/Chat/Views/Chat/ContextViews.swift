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
                        .frame(height: 0.75)

                    Image(systemName: "text.line.first.and.arrowtriangle.forward")
                        .font(.system(size: 10, weight: .medium))

                    Text(caption)
                        .font(LAMFont.mono(10.5))
                        .fixedSize()

                    if summary != nil {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }

                    Rectangle()
                        .fill(LAMColor.border)
                        .frame(height: 0.75)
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
                        .font(LAMFont.label(12))
                        .foregroundStyle(LAMColor.textPrimary)
                    Text(summary)
                        .font(LAMFont.body(13))
                        .foregroundStyle(LAMColor.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                        .fill(LAMColor.surface))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .lamAnimation(.easeOut(duration: 0.2), value: isExpanded)
    }

    private var caption: String {
        summary == nil
            ? String(localized: "Модель не видит \(hiddenCount) сообщ. выше")
            : String(localized: "Модель помнит \(hiddenCount) сообщ. выше в пересказе")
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
        .lamAnimation(.easeOut(duration: 0.2), value: isEditing)
        .lamAnimation(.easeOut(duration: 0.2), value: showsMeter)
    }

    private var editingRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(LAMColor.accent)
            Text(String(localized: "Изменение сообщения: ответы после него будут заменены"))
                .font(LAMFont.mono(10.5))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 6)
            Button(String(localized: "Отмена"), action: onCancelEditing)
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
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
                    .font(LAMFont.mono(10))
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
                .font(LAMFont.body(13))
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
