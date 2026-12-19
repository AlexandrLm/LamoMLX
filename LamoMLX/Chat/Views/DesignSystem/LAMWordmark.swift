import SwiftUI

// MARK: - Wordmark

/// The lowercase dot-matrix `lam` signature from the master artwork: the
/// signal dot is the top of the `l`, not a badge beside the word. Use it for
/// identity, not as a heading for every screen.
struct LAMWordmark: View {
    var dotSize: CGFloat = 3.5
    var spacing: CGFloat = 3
    var color: Color = LAMColor.textPrimary
    var isLive = false
    var animates = false

    var body: some View {
        let layout = DotMatrixLayout.wordmark(dotSize: dotSize, spacing: spacing)
        // The artwork draws the signal dot larger than the letter dots.
        let signalDiameter = dotSize * 1.5
        let inset = (dotSize - signalDiameter) / 2

        DotMatrixText(
            text: "lam",
            layout: layout,
            dotSize: dotSize,
            spacing: spacing,
            color: color,
            animates: animates
        )
        .overlay(alignment: .topLeading) {
            LAMSignalDot(diameter: signalDiameter, pulses: isLive)
                .offset(x: inset, y: inset)
        }
        .frame(
            width: layout.size.width,
            height: layout.size.height,
            alignment: .topLeading
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("LAM")
    }
}

// MARK: - Wordmark geometry

extension DotMatrixLayout {
    /// Rows of the wordmark's lowercase `a`, in cell units from its left edge.
    static let wordmarkA: [(row: Int, columns: [Double])] = [
        (2, [1, 2, 3]),
        (3, [0, 4]),
        (4, [0, 4]),
        (5, [0, 4]),
        (6, [1, 2, 3, 4]),
    ]

    /// Rows of the wordmark's lowercase `m`.
    static let wordmarkM: [(row: Int, columns: [Double])] = [
        (2, [1, 2, 4, 5]),
        (3, [0, 3, 6]),
        (4, [0, 3, 6]),
        (5, [0, 3, 6]),
        (6, [0, 3, 6]),
    ]

    /// The `i am ai` line that plays on the name: the wordmark's own `a` and
    /// `m`, and an `i` cut like its `l` — a stem with a rounded foot — but at
    /// x-height, under a signal dot. The dots of the two `i`s are returned
    /// separately as top-left cell positions, so the caller can draw them
    /// larger and in the signal colour, as the wordmark does.
    static func iAmAI(dotSize: CGFloat, spacing: CGFloat) -> (letters: DotMatrixLayout, tittles: [CGPoint]) {
        let cell = dotSize + spacing
        var dots: [Dot] = []
        var tittles: [CGPoint] = []

        func add(_ column: Double, _ row: Int) {
            dots.append(Dot(xPosition: CGFloat(column) * cell, yPosition: CGFloat(row) * cell, delay: 0))
        }

        func addI(at column: Double) {
            tittles.append(CGPoint(x: CGFloat(column) * cell, y: 0))
            for row in 2...5 {
                add(column, row)
            }
            add(column + 1, 6)
        }

        func addGlyph(_ rows: [(row: Int, columns: [Double])], at offset: Double) {
            for entry in rows {
                for column in entry.columns {
                    add(offset + column, entry.row)
                }
            }
        }

        // Letter gaps are the wordmark's: `a` starts 1.58 columns after the
        // last ink of the letter before it, `m` 1.85. A word space adds three
        // columns to the letter gap.
        let wordSpace = 3.0
        addI(at: 0)
        let firstA = 1 + 1.58 + wordSpace
        addGlyph(wordmarkA, at: firstA)
        let m = firstA + 4 + 1.85
        addGlyph(wordmarkM, at: m)
        let secondA = m + 6 + 1.58 + wordSpace
        addGlyph(wordmarkA, at: secondA)
        addI(at: secondA + 4 + 1.85)

        let maxX = dots.map(\.xPosition).max() ?? 0
        let maxY = dots.map(\.yPosition).max() ?? 0
        return (
            DotMatrixLayout(dots: dots, size: CGSize(width: maxX + dotSize, height: maxY + dotSize)),
            tittles
        )
    }

    /// The `lam` mark from the brand artwork, on one shared grid. Column
    /// offsets are the artwork's own: the letters are not evenly spaced.
    static func wordmark(dotSize: CGFloat, spacing: CGFloat) -> DotMatrixLayout {
        let cell = dotSize + spacing
        var dots: [Dot] = []

        func add(_ column: Double, _ row: Int) {
            dots.append(
                Dot(
                    xPosition: CGFloat(column) * cell,
                    yPosition: CGFloat(row) * cell,
                    delay: 0
                )
            )
        }

        // l: five stem dots under the green cap and a rounded foot.
        for row in 1...5 {
            add(0, row)
        }
        add(1, 6)

        // a and m are x-height letters: they start on row 2.
        for entry in wordmarkA {
            for column in entry.columns {
                add(2.58 + column, entry.row)
            }
        }
        for entry in wordmarkM {
            for column in entry.columns {
                add(8.43 + column, entry.row)
            }
        }

        let maxX = dots.map(\.xPosition).max() ?? 0
        let maxY = dots.map(\.yPosition).max() ?? 0
        let span = max(maxX, 1)

        // Left-to-right assembly, as in `DotMatrixFont.layout`.
        for index in dots.indices {
            dots[index].delay = 0.6 * Double(dots[index].xPosition / span)
        }

        return DotMatrixLayout(
            dots: dots,
            size: CGSize(width: maxX + dotSize, height: maxY + dotSize)
        )
    }
}
