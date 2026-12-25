import SwiftUI

/// What was said, newest at the bottom. The answer brightens sentence by
/// sentence as it is spoken, one sentence ahead of the voice: the words being
/// heard are always in sight. Earlier exchanges stay above, a scroll away.
struct VoiceCallTranscript: View {
    let turns: [VoiceTurn]
    /// What the caller is saying right now.
    let partial: String
    let isListening: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: LAMSpace.section) {
                ForEach(turns) { turn in
                    VoiceTurnText(
                        turn: turn, isCurrent: turn.id == turns.last?.id && partial.isEmpty)
                }

                if !partial.isEmpty {
                    Text(verbatim: partial)
                        .font(LAMFont.title)
                        .foregroundStyle(LAMColor.textPrimary)
                        .transition(.opacity)
                } else if turns.isEmpty, isListening {
                    DotMatrixHeading(
                        text: String(localized: "Скажите что-нибудь"),
                        color: LAMColor.textSecondary)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .mask(edges)
        .lamAnimation(LAMMotion.fade, value: turns.count)
        .lamAnimation(LAMMotion.fade, value: partial.isEmpty)
    }

    /// Text leaves the screen softly: there is no bar above it to hide under.
    private var edges: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 20)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 20)
        }
    }
}

private struct VoiceTurnText: View {
    let turn: VoiceTurn
    let isCurrent: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    /// Large text leaves room only for what is being heard.
    private var upcoming: String {
        turn.isInterrupted || typeSize.isAccessibilitySize ? "" : turn.upcoming
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(verbatim: turn.user)
                .font(LAMFont.row)
                .foregroundStyle(LAMColor.textSecondary)

            if let activity = turn.runningActivity, turn.heardCount == 0 {
                HStack(spacing: 8) {
                    LAMActivityDots(active: true)
                    Text(verbatim: activity.title)
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textSecondary)
                }
                .accessibilityElement(children: .combine)
            } else if turn.heardCount > 0 || !upcoming.isEmpty {
                answer
            }
        }
        .opacity(isCurrent ? 1 : 0.55)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private var answer: some View {
        // Sentences are pieces of one text, so it wraps as one.
        let heard = Text(verbatim: turn.heard).foregroundStyle(LAMColor.textPrimary)
        let gap = turn.heardCount > 0 && !upcoming.isEmpty ? " " : ""
        let ahead = Text(verbatim: gap + upcoming).foregroundStyle(LAMColor.textTertiary)
        return Text("\(heard)\(ahead)")
            .font(isCurrent ? LAMFont.title : LAMFont.row)
            .lineSpacing(3)
            .contentTransition(.opacity)
            .lamAnimation(LAMMotion.fade, value: turn.heardCount)
            .accessibilityLabel(Text(verbatim: turn.answer))
    }
}
