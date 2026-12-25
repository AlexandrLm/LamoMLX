import SwiftUI

/// Sound as columns of dots: the louder the moment, the taller its column. The
/// played part is lit. With `onSeek` it is also the scrubber of a player.
struct LAMDotWaveform: View {
    /// Loudness from 0 to 1, evenly spread over the whole recording.
    let levels: [Float]
    var progress: Double = 0
    var dotSize: CGFloat = 2.6
    var spacing: CGFloat = 1.9
    /// The place under the finger, from 0 to 1.
    var onSeek: ((Double) -> Void)?
    var onSeekEnded: () -> Void = {}

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        GeometryReader { proxy in
            Canvas { canvas, size in
                draw(in: &canvas, size: size)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let width = max(proxy.size.width, 1)
                        onSeek?(min(max(gesture.location.x / width, 0), 1))
                    }
                    .onEnded { _ in onSeekEnded() },
                isEnabled: onSeek != nil && isEnabled)
        }
        .accessibilityHidden(true)
    }

    private func draw(in canvas: inout GraphicsContext, size: CGSize) {
        let pitch = dotSize + spacing
        let columns = Int((size.width + spacing) / pitch)
        // An odd count keeps one row in the middle: silence is a single dot.
        let fitting = Int((size.height + spacing) / pitch)
        let rows = fitting.isMultiple(of: 2) ? fitting - 1 : fitting
        guard columns > 0, rows > 0 else { return }

        let left = (size.width - CGFloat(columns) * pitch + spacing) / 2
        let top = (size.height - CGFloat(rows) * pitch + spacing) / 2
        let middle = rows / 2
        let played = Int((min(max(progress, 0), 1) * Double(columns)).rounded())

        var grid = Path()
        var ahead = Path()
        var lit = Path()
        for column in 0..<columns {
            let reach = Int((level(at: column, of: columns) * Float(middle)).rounded())
            for row in 0..<rows {
                let dot = CGRect(
                    x: left + CGFloat(column) * pitch, y: top + CGFloat(row) * pitch,
                    width: dotSize, height: dotSize)
                if abs(row - middle) > reach {
                    grid.addEllipse(in: dot)
                } else if column < played {
                    lit.addEllipse(in: dot)
                } else {
                    ahead.addEllipse(in: dot)
                }
            }
        }
        canvas.fill(grid, with: .color(LAMColor.border.opacity(0.5)))
        canvas.fill(ahead, with: .color(LAMColor.textTertiary))
        canvas.fill(lit, with: .color(LAMColor.accent))
    }

    /// The loudest moment under a column, so short words do not disappear.
    private func level(at column: Int, of columns: Int) -> Float {
        guard !levels.isEmpty else { return 0 }
        let from = min(column * levels.count / columns, levels.count - 1)
        let to = min(max(from + 1, (column + 1) * levels.count / columns), levels.count)
        return levels[from..<to].max() ?? 0
    }

    /// Looks like speech. It stands where there is no recording yet.
    static let sample: [Float] = (0..<96).map { index in
        let time = Float(index)
        let phrase = max(0.06, 0.62 + 0.38 * sin(time * 0.23) - 0.3 * cos(time * 0.61))
        let syllable = 0.5 + 0.5 * sin(time * 1.9) * cos(time * 0.73 + 1)
        return min(1, phrase * syllable + 0.08)
    }
}
