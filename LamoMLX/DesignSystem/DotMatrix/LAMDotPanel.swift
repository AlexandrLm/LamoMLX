import SwiftUI

/// A tiny dot display, five by five. It shows work the way the wordmark shows
/// letters: every finished step lights a dot, and while nothing can be counted
/// yet a wave runs across it.
struct LAMDotPanel: View {
    enum Dot: Equatable {
        case done
        case failed
        case active
    }

    enum Content: Equatable {
        /// Lit dots in reading order; the rest of the panel stays dim.
        case steps([Dot])
        case wave
        /// A still figure: the work behind it is over.
        case diamond
    }

    static let side = 5
    static let capacity = side * side

    let content: Content
    var dotSize: CGFloat = 3
    var spacing: CGFloat = 1.8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isMoving: Bool {
        guard !reduceMotion else { return false }
        return switch content {
        case .wave: true
        case .steps(let dots): dots.contains(.active)
        case .diamond: false
        }
    }

    private var length: CGFloat {
        CGFloat(Self.side) * dotSize + CGFloat(Self.side - 1) * spacing
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !isMoving)) { timeline in
            let time = isMoving ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { canvas, _ in
                for index in 0..<Self.capacity {
                    let column = index % Self.side
                    let row = index / Self.side
                    let look = appearance(at: index, column: column, row: row, time: time)
                    let rect = CGRect(
                        x: CGFloat(column) * (dotSize + spacing),
                        y: CGFloat(row) * (dotSize + spacing),
                        width: dotSize, height: dotSize)
                    canvas.fill(Path(ellipseIn: rect), with: .color(look.color.opacity(look.opacity)))
                }
            }
        }
        .frame(width: length, height: length)
        .accessibilityHidden(true)
    }

    private func appearance(
        at index: Int, column: Int, row: Int, time: TimeInterval
    ) -> (color: Color, opacity: Double) {
        let off = (LAMColor.textTertiary, 0.35)
        switch content {
        case .wave:
            guard isMoving else { return row == 2 ? (LAMColor.accent, 1) : off }
            let wave = sin(time * 4.2 - Double(column + row) * 0.75)
            return wave > 0 ? (LAMColor.accent, 0.25 + 0.75 * wave) : off
        case .diamond:
            let distance = abs(column - Self.side / 2) + abs(row - Self.side / 2)
            return distance <= Self.side / 2 ? (LAMColor.textSecondary, 1) : off
        case .steps(let dots):
            // A long run keeps its newest steps in view.
            let visible = dots.suffix(Self.capacity)
            guard index < visible.count else { return off }
            switch visible[visible.startIndex + index] {
            case .done: return (LAMColor.accent, 1)
            case .failed: return (LAMColor.warning, 1)
            case .active:
                return (LAMColor.accent, isMoving ? 0.6 + 0.4 * sin(time * 6) : 0.6)
            }
        }
    }
}
