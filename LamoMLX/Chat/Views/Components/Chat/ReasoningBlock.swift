import SwiftUI

/// Тихая раскрывающаяся карточка с «размышлениями» модели.
///
/// Свёрнута по умолчанию, чтобы длинные мысли не выталкивали ответ с экрана.
/// В развёрнутом виде текст ограничен по высоте и прокручивается внутри карточки,
/// а во время стриминга сам следует за новым текстом.
struct ReasoningBlock: View {
    let text: String
    let isStreaming: Bool
    let isWaitingForAnswer: Bool
    let isExpanded: Bool
    var onToggle: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let maxContentHeight: CGFloat = 240

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    /// Мысли дописаны, ответ ещё не начался.
    private var isThinking: Bool { isStreaming && isWaitingForAnswer }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if isExpanded {
                Rectangle()
                    .fill(LAMColor.border.opacity(0.6))
                    .frame(height: 0.5)
                    .padding(.horizontal, 12)

                content
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(shape.fill(LAMColor.surfaceMuted.opacity(0.45)))
        .overlay(shape.strokeBorder(LAMColor.border.opacity(0.7), lineWidth: 0.5))
        .clipShape(shape)
        .animation(.snappy(duration: 0.28), value: isExpanded)
        .sensoryFeedback(.selection, trigger: isExpanded)
    }

    // MARK: - Header

    private var header: some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) {
                onToggle()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isThinking ? LAMColor.signal : LAMColor.textTertiary)
                    .symbolEffect(
                        .variableColor.iterative.reversing,
                        isActive: isThinking && !reduceMotion
                    )

                Text("Размышления")
                    .font(LAMFont.micro(10.5))
                    .tracking(1.1)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textSecondary)
                    .shimmering(active: isThinking && !reduceMotion)

                Text(wordCountLabel)
                    .font(LAMFont.micro(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: wordCount)

                if isThinking {
                    LAMActivityDots(
                        dotCount: 3,
                        diameter: 2.5,
                        spacing: 2.5
                    )
                    .padding(.leading, 2)
                    .transition(.opacity)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(LAMColor.textTertiary)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.2), value: isThinking)
        .accessibilityLabel(isExpanded ? "Скрыть размышления" : "Показать размышления")
        .accessibilityValue(isExpanded ? "развёрнуто" : "свёрнуто")
        .accessibilityHint(wordCountLabel)
    }

    // MARK: - Content

    private var content: some View {
        HStack(alignment: .top, spacing: 11) {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [LAMColor.signal.opacity(0.55), LAMColor.border.opacity(0.4)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 2)
                .padding(.vertical, 2)

            ScrollView(.vertical, showsIndicators: false) {
                FormattedText(text: text, compact: true, isStreaming: isStreaming)
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
            .frame(maxHeight: maxContentHeight)
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(isStreaming ? .bottom : .top)
            .mask(edgeFade)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    /// Мягкое затухание текста у верхнего и нижнего края окна прокрутки.
    private var edgeFade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 8)
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 14)
        }
    }

    // MARK: - Word count

    private var wordCount: Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    private var wordCountLabel: String {
        "\(wordCount) \(Self.wordForm(wordCount))"
    }

    private static func wordForm(_ count: Int) -> String {
        let lastTwo = count % 100
        if (11 ... 14).contains(lastTwo) {
            return "слов"
        }
        switch count % 10 {
        case 1: return "слово"
        case 2 ... 4: return "слова"
        default: return "слов"
        }
    }
}

// MARK: - Shimmer

private extension View {
    /// Бегущий блик по тексту: приглушает всё, кроме движущегося светлого пятна.
    @ViewBuilder
    func shimmering(active: Bool) -> some View {
        if active {
            mask {
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let p = (t.truncatingRemainder(dividingBy: 1.6) / 1.6) * 2.0 - 0.5 // -0.5 ... 1.5

                    LinearGradient(
                        colors: [.black.opacity(0.4), .black, .black.opacity(0.4)],
                        startPoint: UnitPoint(x: p - 0.35, y: 0.5),
                        endPoint: UnitPoint(x: p + 0.35, y: 0.5)
                    )
                }
            }
        } else {
            self
        }
    }
}