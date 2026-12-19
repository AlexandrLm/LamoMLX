import SwiftUI

/// The brand's slider: a row of dots instead of a track. Dots up to the value
/// are lit, the knob is one larger signal dot, and an optional ring marks a
/// reference value (the model's recommendation) so drifting from it is
/// visible without reading numbers.
///
/// Tapping jumps to the spot, dragging scrubs, every step clicks. VoiceOver
/// adjusts it like a system slider.
struct LAMDotSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// Reference value drawn as a ring on the track; hidden while the value
    /// sits on it.
    var marker: Double?
    let label: String
    let valueText: String

    @Environment(\.isEnabled) private var isEnabled
    @State private var isDragging = false

    private static let dotDiameter: CGFloat = 2.6
    private static let pitch: CGFloat = 6.5
    private static let knob: CGFloat = 12
    private static let knobActive: CGFloat = 18

    var body: some View {
        GeometryReader { proxy in
            let inset = Self.knobActive / 2
            let trackWidth = max(proxy.size.width - inset * 2, 1)
            let midY = proxy.size.height / 2

            ZStack(alignment: .topLeading) {
                Canvas { canvas, size in
                    drawTrack(in: &canvas, inset: inset, width: trackWidth, midY: midY)
                }

                Circle()
                    .fill(isEnabled ? LAMColor.accent : LAMColor.textTertiary)
                    .frame(
                        width: isDragging ? Self.knobActive : Self.knob,
                        height: isDragging ? Self.knobActive : Self.knob
                    )
                    .position(x: inset + trackWidth * fraction, y: midY)
                    .lamAnimation(.spring(response: 0.25, dampingFraction: 0.7), value: isDragging)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        set(fraction: (gesture.location.x - inset) / trackWidth)
                    }
                    .onEnded { _ in isDragging = false }
            )
        }
        .frame(height: 28)
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
    }

    private var fraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return CGFloat(min(max((value - range.lowerBound) / span, 0), 1))
    }

    private func set(fraction raw: CGFloat) {
        let clamped = Double(min(max(raw, 0), 1))
        let span = range.upperBound - range.lowerBound
        let stepped = (clamped * span / step).rounded() * step + range.lowerBound
        let newValue = min(max(stepped, range.lowerBound), range.upperBound)
        if abs(newValue - value) > step / 1000 {
            value = newValue
        }
    }

    /// Lit dots up to the knob, quiet dots after it, and the reference ring.
    private func drawTrack(in canvas: inout GraphicsContext, inset: CGFloat, width: CGFloat, midY: CGFloat) {
        let count = max(2, Int(width / Self.pitch) + 1)
        let gap = width / CGFloat(count - 1)
        let knobX = inset + width * fraction
        let diameter = Self.dotDiameter

        var lit = Path()
        var idle = Path()
        for index in 0..<count {
            let x = inset + CGFloat(index) * gap
            let rect = CGRect(x: x - diameter / 2, y: midY - diameter / 2, width: diameter, height: diameter)
            if x <= knobX + 0.5 {
                lit.addEllipse(in: rect)
            } else {
                idle.addEllipse(in: rect)
            }
        }
        canvas.fill(idle, with: .color(LAMColor.borderStrong))
        canvas.fill(lit, with: .color(isEnabled ? LAMColor.accent : LAMColor.textTertiary))

        if let marker, abs(marker - value) > step / 2 {
            let span = range.upperBound - range.lowerBound
            let markerFraction = span > 0 ? CGFloat((marker - range.lowerBound) / span) : 0
            let x = inset + width * min(max(markerFraction, 0), 1)
            let ring = CGRect(x: x - 4, y: midY - 4, width: 8, height: 8)
            canvas.stroke(Path(ellipseIn: ring), with: .color(LAMColor.textSecondary), lineWidth: 1)
        }
    }
}
