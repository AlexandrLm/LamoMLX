import SwiftUI

/// The face of a call: a round field of dots. Loudness runs through it from
/// the middle to the edge, so the caller sees that they are heard, and sees
/// the voice that answers. While the call prepares the dots light up with
/// the download; while the model thinks, a beam goes around.
struct VoiceCallOrb: View {
    let phase: VoiceCallController.Phase
    let level: VoiceLevelMeter
    var isMuted = false
    /// Download fraction, when something is being downloaded.
    var progress: Double?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isMoving: Bool {
        guard !reduceMotion else { return false }
        switch phase {
        case .preparing, .thinking, .speaking: return true
        case .listening: return !isMuted
        case .idle, .onHold, .failed: return false
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isMoving)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let picture = OrbPicture(
                phase: phase, time: isMoving ? time : 0,
                levels: isMoving ? levels(at: time) : [],
                progress: progress, isMuted: isMuted)
            Canvas { canvas, size in picture.draw(in: &canvas, size: size) }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func levels(at time: TimeInterval) -> [Float] {
        level.advance(to: time)
        return level.history
    }
}

/// One frame of the field.
private struct OrbPicture {
    let phase: VoiceCallController.Phase
    let time: TimeInterval
    /// Loudness over the last second and a half, newest last.
    let levels: [Float]
    let progress: Double?
    let isMuted: Bool

    /// Dots across the field; odd, so that one is in the middle.
    private static let across = 25
    /// Dots of the same strength are drawn in one go.
    private static let shades = 10

    private struct Dot {
        /// 0 in the middle, 1 at the edge.
        let distance: Double
        /// 0...1 around the circle, from the top.
        let turn: Double
        let x: Int
        let y: Int
    }

    private static let dots: [Dot] = {
        let middle = Double(across / 2)
        return (0..<across).flatMap { y in
            (0..<across).compactMap { x -> Dot? in
                let dx = Double(x) - middle
                let dy = Double(y) - middle
                let distance = (dx * dx + dy * dy).squareRoot() / (middle + 0.35)
                guard distance <= 1 else { return nil }
                let turn = (atan2(dx, -dy) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
                return Dot(distance: distance, turn: turn, x: x, y: y)
            }
        }
    }()

    func draw(in canvas: inout GraphicsContext, size: CGSize) {
        let side = min(size.width, size.height)
        let pitch = side / CGFloat(Self.across)
        let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
        var paths = [Path](repeating: Path(), count: Self.shades + 1)

        for dot in Self.dots {
            let strength = min(max(strength(of: dot), 0), 1)
            let shade = Int((strength * Double(Self.shades)).rounded())
            let diameter = pitch * (0.24 + 0.56 * strength)
            paths[shade].addEllipse(
                in: CGRect(
                    x: origin.x + (CGFloat(dot.x) + 0.5) * pitch - diameter / 2,
                    y: origin.y + (CGFloat(dot.y) + 0.5) * pitch - diameter / 2,
                    width: diameter, height: diameter))
        }
        for (shade, path) in paths.enumerated() where !path.isEmpty {
            let strength = Double(shade) / Double(Self.shades)
            let color = strength < 0.12 ? LAMColor.textPrimary : tint
            canvas.fill(path, with: .color(color.opacity(0.16 + 0.84 * strength)))
        }
    }

    private var tint: Color {
        switch phase {
        case .failed: LAMColor.danger
        case .listening where !isMuted: LAMColor.textPrimary
        case .onHold, .idle, .listening: LAMColor.textSecondary
        case .preparing, .thinking, .speaking: LAMColor.accent
        }
    }

    private func strength(of dot: Dot) -> Double {
        // Dots near the edge are weaker: the field has no hard border.
        let fade = 1 - 0.55 * dot.distance * dot.distance
        switch phase {
        case .preparing:
            if let progress {
                return dot.turn <= progress ? 0.75 * fade : 0
            }
            let wave = 0.5 + 0.5 * sin(time * 2.4 - dot.distance * 5)
            return 0.55 * wave * fade
        case .thinking:
            let beam = (dot.turn - time * 0.55).truncatingRemainder(dividingBy: 1)
            let behind = beam < 0 ? beam + 1 : beam
            let ring = 1 - abs(dot.distance - 0.62) * 2.2
            return max(0, ring) * pow(behind, 2.2)
        case .listening where !isMuted, .speaking:
            guard !levels.isEmpty else { return resting(dot) }
            // A sound reaches the edge in about 0.8 s.
            let position = Double(levels.count - 1) - dot.distance * 24
            let index = max(0, min(Int(position), levels.count - 1))
            return max(resting(dot), Double(levels[index]) * fade)
        case .failed, .onHold, .idle, .listening:
            return resting(dot)
        }
    }

    /// A quiet call is a small bright middle that breathes.
    private func resting(_ dot: Dot) -> Double {
        let radius = 0.2 + 0.03 * sin(time * 1.8)
        return dot.distance < radius ? 0.6 * (1 - dot.distance / (radius * 1.6)) + 0.2 : 0
    }
}

#if DEBUG
    #Preview("Поле") {
        let meter = VoiceLevelMeter()
        VStack(spacing: 24) {
            VoiceCallOrb(phase: .preparing, level: meter, progress: 0.4)
            VoiceCallOrb(phase: .thinking, level: meter)
            VoiceCallOrb(phase: .listening, level: meter)
        }
        .padding(40)
        .background(Color.screenBackground)
        .onAppear { meter.set(rms: 0.1) }
    }
#endif
