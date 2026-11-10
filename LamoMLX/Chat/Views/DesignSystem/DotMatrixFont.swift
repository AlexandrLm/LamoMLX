import CoreGraphics

/// A compact 5 × 7 dot-matrix font for brand marks and micro labels.
///
/// The face is deliberately limited to Latin capitals, digits and a few
/// technical separators: it is a display face, never body copy.
enum DotMatrixFont {
    static let glyphWidth = 5
    static let glyphHeight = 7

    static func layout(
        _ text: String,
        dotSize: CGFloat,
        spacing: CGFloat
    ) -> DotMatrixLayout {
        let cell = dotSize + spacing
        var dots: [DotMatrixLayout.Dot] = []
        var column = 0
        var widestColumn = 0
        var isFirst = true

        for character in text.uppercased() {
            if character == " " {
                column += 3
                widestColumn = max(widestColumn, column)
                isFirst = true
                continue
            }

            let rows = DotMatrixGlyphs.table[character] ?? fallbackGlyph
            if !isFirst {
                column += 1
            }
            isFirst = false

            for (row, line) in rows.enumerated() {
                for (index, cellValue) in line.enumerated() where cellValue == "#" {
                    dots.append(
                        DotMatrixLayout.Dot(
                            xPosition: CGFloat(column + index) * cell,
                            yPosition: CGFloat(row) * cell,
                            delay: 0
                        )
                    )
                }
            }

            column += glyphWidth
            widestColumn = max(widestColumn, column)
        }

        let width = max(0, CGFloat(widestColumn) * cell - spacing)
        let height = max(0, CGFloat(glyphHeight) * cell - spacing)

        // Left-to-right assembly: each dot waits for its column to light up.
        // The last column is `widestColumn - 1`; measuring from the glyph width
        // clamped every column of a wide glyph to the same maximum delay.
        let denominator = max(CGFloat(widestColumn - 1), 1)
        for index in dots.indices {
            dots[index].delay = 0.6 * Double(
                min(1, max(0, dots[index].xPosition / (denominator * cell)))
            )
        }

        return DotMatrixLayout(
            dots: dots,
            size: CGSize(width: width, height: height)
        )
    }

    private static let fallbackGlyph = [
        "#####",
        "#...#",
        "...#.",
        "..#..",
        "..#..",
        ".....",
        "..#..",
    ]
}

struct DotMatrixLayout {
    struct Dot {
        let xPosition: CGFloat
        let yPosition: CGFloat
        var delay: Double
    }

    let dots: [Dot]
    let size: CGSize
}
/// Glyph tables for `DotMatrixFont`, split so each declaration stays small.
enum DotMatrixGlyphs {
    static let table: [Character: [String]] =
        DotMatrixGlyphsUppercase.table
        .merging(DotMatrixGlyphsTechnical.table) { first, _ in first }
}

enum DotMatrixGlyphsUppercase {
    static let table: [Character: [String]] = [
        "A": [
            ".###.",
            "#...#",
            "#...#",
            "#####",
            "#...#",
            "#...#",
            "#...#"
        ],
        "B": [
            "####.",
            "#...#",
            "#...#",
            "####.",
            "#...#",
            "#...#",
            "####."
        ],
        "C": [
            ".####",
            "#....",
            "#....",
            "#....",
            "#....",
            "#....",
            ".####"
        ],
        "D": [
            "####.",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "####."
        ],
        "E": [
            "#####",
            "#....",
            "#....",
            "####.",
            "#....",
            "#....",
            "#####"
        ],
        "F": [
            "#####",
            "#....",
            "#....",
            "####.",
            "#....",
            "#....",
            "#...."
        ],
        "G": [
            ".####",
            "#....",
            "#....",
            "#.###",
            "#...#",
            "#...#",
            ".####"
        ],
        "H": [
            "#...#",
            "#...#",
            "#...#",
            "#####",
            "#...#",
            "#...#",
            "#...#"
        ],
        "I": [
            "#####",
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            "#####"
        ],
        "J": [
            "..###",
            "...#.",
            "...#.",
            "...#.",
            "...#.",
            "#..#.",
            ".##.."
        ],
        "K": [
            "#...#",
            "#..#.",
            "#.#..",
            "##...",
            "#.#..",
            "#..#.",
            "#...#"
        ],
        "L": [
            "#....",
            "#....",
            "#....",
            "#....",
            "#....",
            "#....",
            "#####"
        ],
        "M": [
            "#...#",
            "##.##",
            "#.#.#",
            "#.#.#",
            "#...#",
            "#...#",
            "#...#"
        ],
        "N": [
            "#...#",
            "##..#",
            "##..#",
            "#.#.#",
            "#..##",
            "#..##",
            "#...#"
        ],
        "O": [
            ".###.",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            ".###."
        ],
        "P": [
            "####.",
            "#...#",
            "#...#",
            "####.",
            "#....",
            "#....",
            "#...."
        ],
        "Q": [
            ".###.",
            "#...#",
            "#...#",
            "#...#",
            "#.#.#",
            "#..#.",
            ".##.#"
        ],
        "R": [
            "####.",
            "#...#",
            "#...#",
            "####.",
            "#.#..",
            "#..#.",
            "#...#"
        ],
        "S": [
            ".####",
            "#....",
            "#....",
            ".###.",
            "....#",
            "....#",
            "####."
        ],
        "T": [
            "#####",
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            "..#.."
        ],
        "U": [
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            ".###."
        ],
        "V": [
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            ".#.#.",
            "..#.."
        ],
        "W": [
            "#...#",
            "#...#",
            "#...#",
            "#.#.#",
            "#.#.#",
            "##.##",
            "#...#"
        ],
        "X": [
            "#...#",
            "#...#",
            ".#.#.",
            "..#..",
            ".#.#.",
            "#...#",
            "#...#"
        ],
        "Y": [
            "#...#",
            "#...#",
            ".#.#.",
            "..#..",
            "..#..",
            "..#..",
            "..#.."
        ],
        "Z": [
            "#####",
            "....#",
            "...#.",
            "..#..",
            ".#...",
            "#....",
            "#####"
        ]
    ]
}

enum DotMatrixGlyphsTechnical {
    static let table: [Character: [String]] = [
        "0": [
            ".###.",
            "#...#",
            "#..##",
            "#.#.#",
            "##..#",
            "#...#",
            ".###."
        ],
        "1": [
            "..#..",
            ".##..",
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            ".###."
        ],
        "2": [
            ".###.",
            "#...#",
            "....#",
            "...#.",
            "..#..",
            ".#...",
            "#####"
        ],
        "3": [
            "####.",
            "....#",
            "....#",
            ".###.",
            "....#",
            "....#",
            "####."
        ],
        "4": [
            "...#.",
            "..##.",
            ".#.#.",
            "#..#.",
            "#####",
            "...#.",
            "...#."
        ],
        "5": [
            "#####",
            "#....",
            "####.",
            "....#",
            "....#",
            "#...#",
            ".###."
        ],
        "6": [
            ".###.",
            "#....",
            "#....",
            "####.",
            "#...#",
            "#...#",
            ".###."
        ],
        "7": [
            "#####",
            "....#",
            "...#.",
            "..#..",
            ".#...",
            ".#...",
            ".#..."
        ],
        "8": [
            ".###.",
            "#...#",
            "#...#",
            ".###.",
            "#...#",
            "#...#",
            ".###."
        ],
        "9": [
            ".###.",
            "#...#",
            "#...#",
            ".####",
            "....#",
            "....#",
            ".###."
        ],
        "-": [
            ".....",
            ".....",
            ".....",
            "#####",
            ".....",
            ".....",
            "....."
        ],
        ".": [
            ".....",
            ".....",
            ".....",
            ".....",
            ".....",
            ".##..",
            ".##.."
        ],
        ":": [
            ".....",
            ".##..",
            ".##..",
            ".....",
            ".##..",
            ".##..",
            "....."
        ],
        "/": [
            "....#",
            "....#",
            "...#.",
            "..#..",
            ".#...",
            "#....",
            "#...."
        ],
        "!": [
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            ".....",
            "..#.."
        ]
    ]
}
