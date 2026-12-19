import SwiftUI

/// Empty transcript: the dot-matrix wordmark in the middle of the viewport on
/// a dot field. When the screen opens, a ring of lit dots runs out from the
/// mark as it lands, then the field rests; nothing ticks on an idle screen.
struct ConversationEmptyView: View {
    var willLoadModel = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var taglineVisible = false

    var body: some View {
        ZStack {
            ConversationDotField()

            VStack(spacing: 0) {
                LAMWordmark(
                    dotSize: 5,
                    spacing: 4.4,
                    isLive: willLoadModel,
                    animates: !reduceMotion
                )

                Text("Intelligence, locally.")
                    .font(LAMFont.micro(9.5))
                    .tracking(2.2)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .padding(.top, 24)
                    .opacity(taglineVisible ? 1 : 0)
                    .offset(y: taglineVisible ? 0 : 6)
            }
            // Optical centre: a mark sits a little above the true middle.
            .offset(y: -28)
        }
        .frame(maxWidth: .infinity)
        // The transcript's top and bottom padding are outside this view, so
        // the field fills exactly the visible area above the composer.
        .containerRelativeFrame(.vertical) { length, _ in
            max(length - 36, 360)
        }
        // The tagline appears when the dots have almost settled.
        .task {
            if reduceMotion {
                taglineVisible = true
                return
            }
            try? await Task.sleep(for: .seconds(1.3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.6)) { taglineVisible = true }
        }
        .onDisappear { taglineVisible = false }
        // Точечное поле и логотип — декор. VoiceOver читает один понятный
        // элемент вместо россыпи точек.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Чат пуст. Напишите сообщение, чтобы начать."))
    }
}

/// The backdrop of the empty chat: a dot grid that is brightest around the
/// mark and fades out toward the edges. On appear one wave of enlarged, lit
/// dots runs outward from the centre, timed to the wordmark landing. The
/// timeline pauses when the wave is gone, so a resting screen costs nothing.
private struct ConversationDotField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var waveStart: Date?

    private static let spacing: CGFloat = 18
    private static let dotDiameter: CGFloat = 1.6
    /// The wave leaves once the wordmark has formed, with its pulse.
    private static let waveDelay: TimeInterval = 1.3
    private static let waveDuration: TimeInterval = 1.7
    /// Half-width of the lit ring, in points: about one grid step, so the
    /// wave reads as a ring of single dots, not a filled disc.
    private static let waveBand: CGFloat = 22

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: waveStart == nil)) { context in
            Canvas { canvas, size in
                draw(in: &canvas, size: size, progress: waveProgress(at: context.date))
            }
        }
        .task {
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(Self.waveDelay))
            guard !Task.isCancelled else { return }
            waveStart = .now
            try? await Task.sleep(for: .seconds(Self.waveDuration))
            waveStart = nil
        }
        .onDisappear { waveStart = nil }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// `nil` once the wave has passed or before it starts.
    private func waveProgress(at date: Date) -> Double? {
        guard let waveStart else { return nil }
        let progress = date.timeIntervalSince(waveStart) / Self.waveDuration
        return (0..<1).contains(progress) ? progress : nil
    }

    private func draw(in canvas: inout GraphicsContext, size: CGSize, progress: Double?) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2 - 28)
        let reach = max(size.width, size.height) * 0.5
        // Ease-out so the ring leaves fast and settles at the edges.
        let eased = progress.map { 1 - pow(1 - $0, 3) }
        // Starts outside the mark so the ring never covers the letters.
        let waveRadius = eased.map { 70 + CGFloat($0) * reach } ?? -1
        // Holds its brightness most of the way, then fades at the edges.
        let waveFade = progress.map { 1 - $0 * $0 } ?? 0

        // Resting dots grouped into a few opacity steps: one path per step
        // keeps the static frame to a handful of fills.
        let steps = 6
        var resting = Array(repeating: Path(), count: steps)
        var litStrength: [(CGRect, Double)] = []

        let spacing = Self.spacing
        var y = spacing / 2
        while y < size.height {
            var x = spacing / 2
            while x < size.width {
                let distance = hypot(x - center.x, y - center.y)
                // Squared falloff: a bright core around the mark, a long
                // quiet tail toward the edges.
                let linear = max(0, 1 - distance / reach)
                let falloff = linear * linear

                let ring = waveRadius > 0
                    ? max(0, 1 - abs(distance - waveRadius) / Self.waveBand) * waveFade
                    : 0

                if ring > 0.05 {
                    let diameter = Self.dotDiameter * (1 + 1.4 * ring)
                    let rect = CGRect(
                        x: x - diameter / 2, y: y - diameter / 2,
                        width: diameter, height: diameter
                    )
                    litStrength.append((rect, ring * (0.45 + 0.55 * linear)))
                } else if falloff > 0 {
                    let step = min(steps - 1, Int(falloff * Double(steps)))
                    resting[step].addEllipse(in: CGRect(
                        x: x - Self.dotDiameter / 2, y: y - Self.dotDiameter / 2,
                        width: Self.dotDiameter, height: Self.dotDiameter
                    ))
                }
                x += spacing
            }
            y += spacing
        }

        for step in 0..<steps {
            let strength = (Double(step) + 0.5) / Double(steps)
            canvas.fill(
                resting[step],
                with: .color(LAMColor.textPrimary.opacity(0.05 + 0.33 * strength))
            )
        }

        for (rect, strength) in litStrength {
            canvas.fill(
                Path(ellipseIn: rect),
                with: .color(LAMColor.accent.opacity(min(1, strength)))
            )
        }
    }
}
