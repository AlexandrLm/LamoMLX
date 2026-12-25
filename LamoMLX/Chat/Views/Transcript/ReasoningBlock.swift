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
        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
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
                shape.strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline)

                if isThinking {
                    thinkingBorder
                        .transition(.opacity)
                }
            }
            .allowsHitTesting(false)
        }
        .clipShape(shape)
        .lamAnimation(LAMMotion.move, value: isExpanded)
        .lamAnimation(LAMMotion.fade, value: isThinking)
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

    /// The line being written right now, without the marks of its formatting.
    private var currentThought: String {
        text.suffix(160)
            .split(separator: "\n").last
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " *#`_-")) } ?? ""
    }

    private var header: some View {
        Button {
            withLAMAnimation(LAMMotion.move) {
                onToggle()
            }
        } label: {
            HStack(spacing: 12) {
                LAMDotPanel(content: isThinking ? .wave : .diamond)

                VStack(alignment: .leading, spacing: 2) {
                    Text(isThinking ? String(localized: "Думает") : String(localized: "Размышления"))
                        .font(LAMFont.label)
                        .foregroundStyle(LAMColor.textPrimary)

                    if isThinking, !isExpanded, !currentThought.isEmpty {
                        Text(verbatim: currentThought)
                            .font(LAMFont.caption)
                            .foregroundStyle(LAMColor.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }

                Spacer(minLength: 8)

                LAMDisclosureIndicator(isExpanded: isExpanded)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lamAnimation(LAMMotion.fade, value: isThinking)
        .accessibilityLabel(isExpanded ? String(localized: "Скрыть размышления") : String(localized: "Показать размышления"))
        .accessibilityValue(isExpanded ? String(localized: "развёрнуто") : String(localized: "свёрнуто"))
    }

    // MARK: - Content

    private var content: some View {
        HStack(alignment: .top, spacing: 12) {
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

            ScrollView(.vertical) {
                FormattedText(text: text, compact: true, isStreaming: isStreaming)
                    .foregroundStyle(LAMColor.textSecondary)
                    // Markdown blocks set the text colour themselves, so an outer
                    // `foregroundStyle` does not reach them; opacity mutes them instead.
                    .opacity(0.62)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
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
