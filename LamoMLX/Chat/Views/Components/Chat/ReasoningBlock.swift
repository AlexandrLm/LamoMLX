import SwiftUI

/// Тихая раскрывающаяся карточка с «размышлениями» модели.
///
/// Свёрнута по умолчанию, чтобы длинные мысли не выталкивали ответ с экрана.
/// В развёрнутом виде текст ограничен по высоте и прокручивается внутри карточки,
/// а во время стриминга сам следует за новым текстом. Пока модель думает,
/// карточка обведена мягко пульсирующей зелёной рамкой.
struct ReasoningBlock: View {
    let text: String
    let isStreaming: Bool
    let isWaitingForAnswer: Bool
    let isExpanded: Bool
    var onToggle: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let maxContentHeight: CGFloat = 240

    /// Цвет «думания». Если фирменный `signal` у тебя зелёный, можно
    /// заменить на `LAMColor.signal`.
    private static let thinkingTint = Color(red: 0.32, green: 0.82, blue: 0.52)

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    /// Модель ещё думает: идёт стриминг, а ответ пока не начался.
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
        .overlay {
            ZStack {
                shape.strokeBorder(LAMColor.border.opacity(0.7), lineWidth: 0.5)

                if isThinking {
                    thinkingBorder
                        .transition(.opacity)
                }
            }
            .allowsHitTesting(false)
        }
        .clipShape(shape)
        .animation(.snappy(duration: 0.28), value: isExpanded)
        .animation(.easeInOut(duration: 0.35), value: isThinking)
        .sensoryFeedback(.selection, trigger: isExpanded)
    }

    /// Зелёная обводка; во время мысли мягко «дышит».
    @ViewBuilder
    private var thinkingBorder: some View {
        let ring = shape.strokeBorder(Self.thinkingTint, lineWidth: 1)

        if reduceMotion {
            ring.opacity(0.8)
        } else {
            ring.phaseAnimator([0.45, 0.95]) { content, phase in
                content.opacity(phase)
            } animation: { _ in
                .easeInOut(duration: 1.1)
            }
        }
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
                    .foregroundStyle(isThinking ? Self.thinkingTint : LAMColor.textTertiary)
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
    }

    // MARK: - Content

    private var content: some View {
        HStack(alignment: .top, spacing: 11) {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            (isThinking ? Self.thinkingTint : LAMColor.signal).opacity(0.55),
                            LAMColor.border.opacity(0.4),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 2)
                .padding(.vertical, 2)

            ScrollView(.vertical, showsIndicators: false) {
                FormattedText(text: text, compact: true, isStreaming: isStreaming)
                    .foregroundStyle(LAMColor.textSecondary)
                    // Markdown-блоки сами задают цвет текста, поэтому внешний
                    // foregroundStyle до них не доходит; приглушаем прозрачностью.
                    .opacity(0.62)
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