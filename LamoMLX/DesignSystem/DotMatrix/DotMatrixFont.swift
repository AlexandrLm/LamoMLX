import CoreGraphics

/// A compact dot-matrix display face for brand marks and micro labels.
///
/// The face covers Latin and Cyrillic capitals, digits and the punctuation
/// that technical labels need (`%`, `+`, `=`, brackets and separators). It is
/// a display face, never body copy. Glyphs have their own column width so
/// narrow marks set tighter than letters.
enum DotMatrixFont {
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
            // Formatted numbers hold non-breaking spaces: "9 %", "1 240".
            if character.isWhitespace {
                column += 3
                widestColumn = max(widestColumn, column)
                isFirst = true
                continue
            }

            let glyph = glyph(for: character)
            let glyphColumns = glyph[0].count
            if !isFirst {
                column += 1
            }
            isFirst = false

            for (row, line) in glyph.enumerated() {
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

            column += glyphColumns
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

    /// One drawing on the same grid, where `#` is a dot.
    static func layout(
        rows: [String],
        dotSize: CGFloat,
        spacing: CGFloat
    ) -> DotMatrixLayout {
        let cell = dotSize + spacing
        let columns = rows.map(\.count).max() ?? 0
        let dots = rows.enumerated().flatMap { row, line in
            line.enumerated().compactMap { column, value in
                value == "#"
                    ? DotMatrixLayout.Dot(
                        xPosition: CGFloat(column) * cell,
                        yPosition: CGFloat(row) * cell,
                        delay: 0.6 * Double(column) / Double(max(columns - 1, 1)))
                    : nil
            }
        }
        return DotMatrixLayout(
            dots: dots,
            size: CGSize(
                width: max(0, CGFloat(columns) * cell - spacing),
                height: max(0, CGFloat(rows.count) * cell - spacing)))
    }

    /// Whether the face has every character: a name typed by the user may hold
    /// anything.
    static func canDraw(_ text: String) -> Bool {
        text.uppercased().allSatisfy { character in
            character.isWhitespace
                || DotMatrixGlyphs.table[DotMatrixGlyphs.separators[character] ?? character] != nil
        }
    }

    /// The drawing of one letter; nil when the face lacks it.
    static func rows(_ letter: String) -> [String]? {
        guard letter.count == 1, canDraw(letter) else { return nil }
        return letter.uppercased().first.map(glyph(for:))
    }

    private static func glyph(for character: Character) -> [String] {
        let normalized = DotMatrixGlyphs.separators[character] ?? character
        return DotMatrixGlyphs.table[normalized] ?? fallbackGlyph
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
        .merging(DotMatrixGlyphsCyrillic.table) { first, _ in first }
        .merging(DotMatrixGlyphsTechnical.table) { first, _ in first }

    /// Typographic dashes share the hyphen glyph, so formatted numbers and
    /// ranges stay on the grid.
    static let separators: [Character: Character] = [
        "–": "-",
        "—": "-",
        "−": "-",
        "‑": "-",
    ]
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
            ".###.",
            "#...#",
            "#....",
            "#....",
            "#....",
            "#...#",
            ".###."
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
            ".###.",
            "#...#",
            "#....",
            "#.###",
            "#...#",
            "#...#",
            ".###."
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
            ".###.",
            "#...#",
            "#....",
            ".###.",
            "....#",
            "#...#",
            ".###."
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

/// Cyrillic capitals on the same 7-row grid as the Latin table. Letters that
/// match the Latin shapes point at the same rows so the two scripts stay
/// visually consistent.
enum DotMatrixGlyphsCyrillic {
    static let table: [Character: [String]] = [
        "А": DotMatrixGlyphsUppercase.table["A"]!,
        "Б": [
            "#####",
            "#....",
            "#....",
            "####.",
            "#...#",
            "#...#",
            "####."
        ],
        "В": DotMatrixGlyphsUppercase.table["B"]!,
        "Г": [
            "#####",
            "#....",
            "#....",
            "#....",
            "#....",
            "#....",
            "#...."
        ],
        "Д": [
            ".###.",
            ".#.#.",
            ".#.#.",
            ".#.#.",
            ".#.#.",
            "#####",
            "#...#"
        ],
        "Е": DotMatrixGlyphsUppercase.table["E"]!,
        "Ё": [
            ".#.#.",
            ".....",
            "#####",
            "#....",
            "####.",
            "#....",
            "#####"
        ],
        "Ж": [
            "#..#..#",
            "#..#..#",
            ".#.#.#.",
            "..###..",
            ".#.#.#.",
            "#..#..#",
            "#..#..#"
        ],
        "З": [
            "####.",
            "....#",
            "....#",
            ".###.",
            "....#",
            "....#",
            "####."
        ],
        "И": [
            "#...#",
            "#...#",
            "#..##",
            "#.#.#",
            "##..#",
            "#...#",
            "#...#"
        ],
        "Й": [
            ".###.",
            ".....",
            "#...#",
            "#..##",
            "#.#.#",
            "##..#",
            "#...#"
        ],
        "К": DotMatrixGlyphsUppercase.table["K"]!,
        "Л": [
            ".###.",
            ".#..#",
            ".#..#",
            ".#..#",
            ".#..#",
            "#...#",
            "#...#"
        ],
        "М": DotMatrixGlyphsUppercase.table["M"]!,
        "Н": DotMatrixGlyphsUppercase.table["H"]!,
        "О": DotMatrixGlyphsUppercase.table["O"]!,
        "П": [
            "#####",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#...#"
        ],
        "Р": DotMatrixGlyphsUppercase.table["P"]!,
        "С": DotMatrixGlyphsUppercase.table["C"]!,
        "Т": DotMatrixGlyphsUppercase.table["T"]!,
        "У": [
            "#...#",
            "#...#",
            ".#.#.",
            "..#..",
            "..#..",
            ".##..",
            "#...."
        ],
        "Ф": [
            "..#..",
            ".###.",
            "#.#.#",
            "#.#.#",
            "#.#.#",
            ".###.",
            "..#.."
        ],
        "Х": DotMatrixGlyphsUppercase.table["X"]!,
        "Ц": [
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
            "#####",
            "....#"
        ],
        "Ч": [
            "#...#",
            "#...#",
            "#...#",
            ".####",
            "....#",
            "....#",
            "....#"
        ],
        "Ш": [
            "#.#.#",
            "#.#.#",
            "#.#.#",
            "#.#.#",
            "#.#.#",
            "#.#.#",
            "#####"
        ],
        "Щ": [
            "#.#.#",
            "#.#.#",
            "#.#.#",
            "#.#.#",
            "#.#.#",
            "#####",
            "....#"
        ],
        "Ъ": [
            "##...",
            ".#...",
            ".#...",
            ".###.",
            ".#..#",
            ".#..#",
            ".###."
        ],
        "Ы": [
            "#....#",
            "#....#",
            "#....#",
            "###..#",
            "#..#.#",
            "#..#.#",
            "###..#"
        ],
        "Ь": [
            "#....",
            "#....",
            "#....",
            "####.",
            "#...#",
            "#...#",
            "####."
        ],
        "Э": [
            ".###.",
            "#...#",
            "....#",
            "..###",
            "....#",
            "#...#",
            ".###."
        ],
        "Ю": [
            "#..#.",
            "#.#.#",
            "#.#.#",
            "###.#",
            "#.#.#",
            "#.#.#",
            "#..#."
        ],
        "Я": [
            ".####",
            "#...#",
            "#...#",
            ".####",
            "..#.#",
            ".#..#",
            "#...#"
        ]
    ]
}

enum DotMatrixGlyphsTechnical {
    static let table: [Character: [String]] = [
        "0": [
            ".###.",
            "#...#",
            "#...#",
            "#...#",
            "#...#",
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
            ".###.",
            "#...#",
            "....#",
            "..##.",
            "....#",
            "#...#",
            ".###."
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
            "....",
            "....",
            "....",
            "####",
            "....",
            "....",
            "...."
        ],
        ".": [
            "..",
            "..",
            "..",
            "..",
            "..",
            "##",
            "##"
        ],
        ",": [
            "..",
            "..",
            "..",
            "..",
            "##",
            "##",
            "#."
        ],
        ":": [
            "..",
            "##",
            "##",
            "..",
            "##",
            "##",
            ".."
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
            "##",
            "##",
            "##",
            "##",
            "##",
            "..",
            "##"
        ],
        "%": [
            "##..#",
            "##..#",
            "...#.",
            "..#..",
            ".#...",
            "#..##",
            "#..##"
        ],
        "+": [
            ".....",
            "..#..",
            "..#..",
            "#####",
            "..#..",
            "..#..",
            "....."
        ],
        "=": [
            "....",
            "....",
            "####",
            "....",
            "####",
            "....",
            "...."
        ],
        "?": [
            ".###.",
            "#...#",
            "....#",
            "...#.",
            "..#..",
            ".....",
            "..#.."
        ],
        "(": [
            ".#",
            "#.",
            "#.",
            "#.",
            "#.",
            "#.",
            ".#"
        ],
        ")": [
            "#.",
            ".#",
            ".#",
            ".#",
            ".#",
            ".#",
            "#."
        ],
        "_": [
            ".....",
            ".....",
            ".....",
            ".....",
            ".....",
            ".....",
            "#####"
        ]
    ]
}
