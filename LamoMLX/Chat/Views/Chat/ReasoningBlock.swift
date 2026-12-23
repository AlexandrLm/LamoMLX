import SwiftUI

/// A quiet expandable card with the model's reasoning.
///
/// Collapsed by default, so long thoughts do not push the answer off the
/// screen. When expanded, the text has a limited height, scrolls inside the
/// card and follows new text during streaming. While the model is thinking,
/// the card has a softly pulsing green border.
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

    /// The model is still thinking: streaming is on and the answer has not begun.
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
        .background(shape.fill(LAMColor.surfaceMuted))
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

    /// The green border; it breathes softly during a thought.
    @ViewBuilder
    private var thinkingBorder: some View {
        let ring = shape.strokeBorder(LAMColor.accent, lineWidth: 1)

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
                    .foregroundStyle(isThinking ? LAMColor.accent : LAMColor.textTertiary)
                    .symbolEffect(
                        .variableColor.iterative.reversing,
                        isActive: isThinking && !reduceMotion
                    )

                Text(String(localized: "Размышления"))
                    .font(LAMFont.micro(10.5))
                    .tracking(1.1)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textSecondary)
                    .shimmering(active: isThinking)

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
        .accessibilityLabel(isExpanded ? String(localized: "Скрыть размышления") : String(localized: "Показать размышления"))
        .accessibilityValue(isExpanded ? String(localized: "развёрнуто") : String(localized: "свёрнуто"))
    }

    // MARK: - Content

    private var content: some View {
        HStack(alignment: .top, spacing: 11) {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            LAMColor.accent.opacity(0.55),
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
                    // Markdown blocks set the text colour themselves, so an outer
                    // `foregroundStyle` does not reach them; opacity mutes them instead.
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

    /// A soft fade at the top and bottom edges of the scrolling text.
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
