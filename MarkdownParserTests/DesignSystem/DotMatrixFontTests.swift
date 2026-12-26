import CoreGraphics
import Foundation
import Testing

@testable import LamoMLX

struct DotMatrixFontTests {
    private static let latin = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    private static let cyrillic = "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ"
    private static let digits = "0123456789"
    private static let symbols = "-.,:/!%+=?()_"

    @Test func everyGlyphUsesTheSameSevenRowGrid() {
        for (character, rows) in DotMatrixGlyphs.table {
            #expect(rows.count == DotMatrixFont.glyphHeight, "\(character)")
            let width = rows[0].count
            #expect(width >= 2, "\(character)")
            for row in rows {
                #expect(row.count == width, "\(character)")
                #expect(row.allSatisfy { $0 == "." || $0 == "#" }, "\(character)")
            }
        }
    }

    @Test func aNameTypedByTheUserIsCheckedBeforeDrawing() {
        #expect(DotMatrixFont.canDraw("Аренда квартиры — 2026"))
        #expect(!DotMatrixFont.canDraw("Рецепты 🍜"))
        #expect(!DotMatrixFont.canDraw("東京"))
    }

    @Test(arguments: DotMatrixIcon.Name.allCases)
    func everyPictogramIsNineEvenRows(name: DotMatrixIcon.Name) {
        #expect(name.rows.count == 9)
        #expect(Set(name.rows.map(\.count)).count == 1)
        #expect(name.rows.joined().allSatisfy { $0 == "." || $0 == "#" })
    }

    @Test func faceCoversLatinCyrillicDigitsAndPunctuation() {
        let required = Self.latin + Self.cyrillic + Self.digits + Self.symbols
        for character in required {
            #expect(DotMatrixGlyphs.table[character] != nil, "Missing \(character)")
        }
    }

    @Test func everyIconIsAFullGridOfOneHeight() {
        for icon in DotMatrixIcon.Name.allCases {
            #expect(icon.rows.count == 9, "\(icon)")
            #expect(Set(icon.rows.map(\.count)).count == 1, "\(icon)")
            #expect(icon.rows.joined().allSatisfy { $0 == "." || $0 == "#" }, "\(icon)")
        }
        // Three columns by two rows of 3 pt cells, without the last gap.
        let layout = DotMatrixFont.layout(rows: ["#.#", ".#."], dotSize: 2, spacing: 1)
        #expect(layout.dots.count == 3)
        #expect(layout.size == CGSize(width: 8, height: 5))
    }

    /// Russian writes "9 %" with a space that does not break.
    @Test(arguments: ["\u{00A0}", "\u{202F}"])
    func everySpaceIsASpace(space: String) {
        let formatted = DotMatrixFont.layout("9\(space)%", dotSize: 2, spacing: 1)
        let plain = DotMatrixFont.layout("9 %", dotSize: 2, spacing: 1)
        #expect(formatted.dots.map(\.xPosition) == plain.dots.map(\.xPosition))
        #expect(DotMatrixFont.canDraw("9\(space)%"))
    }

    @Test func lowercaseInputUsesUppercaseGlyphs() {
        let lower = DotMatrixFont.layout("lam3", dotSize: 2, spacing: 1)
        let upper = DotMatrixFont.layout("LAM3", dotSize: 2, spacing: 1)
        #expect(lower.dots.count == upper.dots.count)
        #expect(lower.size == upper.size)

        let cyrillicLower = DotMatrixFont.layout("ёж", dotSize: 2, spacing: 1)
        let cyrillicUpper = DotMatrixFont.layout("ЁЖ", dotSize: 2, spacing: 1)
        #expect(cyrillicLower.dots.count == cyrillicUpper.dots.count)
        #expect(cyrillicLower.size == cyrillicUpper.size)
    }

    @Test func narrowGlyphsSetTighterThanLetters() {
        let cell = CGFloat(3)
        // 1 (5) + gap (1) + . (2) + gap (1) + 1 (5) = 14 columns.
        let layout = DotMatrixFont.layout("1.1", dotSize: 2, spacing: 1)
        #expect(layout.size.width == 14 * cell - 1)
        #expect(layout.size.height == CGFloat(DotMatrixFont.glyphHeight) * cell - 1)
        #expect(layout.dots.allSatisfy { $0.xPosition >= 0 })

        let hyphens = DotMatrixFont.layout("--", dotSize: 2, spacing: 1)
        // - (4) + gap (1) + - (4) = 9 columns.
        #expect(hyphens.size.width == 9 * cell - 1)
    }

    @Test func typographicDashesUseTheHyphenGlyph() {
        let plain = DotMatrixFont.layout("1-2", dotSize: 2, spacing: 1)
        let enDash = DotMatrixFont.layout("1–2", dotSize: 2, spacing: 1)
        let emDash = DotMatrixFont.layout("1—2", dotSize: 2, spacing: 1)
        #expect(enDash.size == plain.size)
        #expect(emDash.size == plain.size)
        #expect(enDash.dots.count == plain.dots.count)
    }
}
