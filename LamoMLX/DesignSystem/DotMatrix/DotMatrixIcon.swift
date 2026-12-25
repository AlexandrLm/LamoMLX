import SwiftUI

/// A pictogram drawn on the grid of the display face. For a few large tiles
/// that open something: rows, toolbars and buttons use SF Symbols.
struct DotMatrixIcon: View {
    enum Name: CaseIterable {
        case camera
        case photo
        case file
        case globe
        case code
        case app
        case table
        case slides
        case book
        case note
        case text
        case scan
    }

    let name: Name
    var dotSize: CGFloat = 2.4
    var spacing: CGFloat = 0.9
    var color: Color = LAMColor.textPrimary

    var body: some View {
        DotMatrixText(
            text: "",
            layout: DotMatrixFont.layout(
                rows: name.rows, dotSize: dotSize, spacing: spacing),
            dotSize: dotSize,
            spacing: spacing,
            color: color
        )
        .accessibilityHidden(true)
    }
}

extension DotMatrixIcon.Name {
    /// Every icon is nine dots high, so icons in one row share a baseline.
    var rows: [String] {
        switch self {
        case .camera:
            [
                "...#####...",
                "####...####",
                "#.........#",
                "#...###...#",
                "#..#...#..#",
                "#..#...#..#",
                "#..#...#..#",
                "#...###...#",
                "###########",
            ]
        case .photo:
            [
                "###########",
                "#.........#",
                "#......##.#",
                "#..#...##.#",
                "#.#.#.....#",
                "##...#.#..#",
                "#.....#.#.#",
                "#........##",
                "###########",
            ]
        case .file:
            [
                "#####...",
                "#...##..",
                "#...#.#.",
                "#...####",
                "#......#",
                "#.####.#",
                "#......#",
                "#.####.#",
                "########",
            ]
        case .globe:
            [
                "..#####..",
                ".#..#..#.",
                "#..#.#..#",
                "#..#.#..#",
                "#########",
                "#..#.#..#",
                "#..#.#..#",
                ".#..#..#.",
                "..#####..",
            ]
        case .code:
            [
                "......#....",
                "......#....",
                "..#..#..#..",
                ".#...#...#.",
                "#....#....#",
                ".#...#...#.",
                "..#..#..#..",
                "....#......",
                "....#......",
            ]
        case .app:
            [
                "###########",
                "#.........#",
                "#...#.....#",
                "#...##....#",
                "#...###...#",
                "#...##....#",
                "#...#.....#",
                "#.........#",
                "###########",
            ]
        case .table:
            [
                "###########",
                "#....#....#",
                "###########",
                "#....#....#",
                "#....#....#",
                "###########",
                "#....#....#",
                "#....#....#",
                "###########",
            ]
        case .slides:
            [
                "###########",
                "#.........#",
                "#.......#.#",
                "#.....#.#.#",
                "#...#.#.#.#",
                "###########",
                ".....#.....",
                "....#.#....",
                "...#...#...",
            ]
        case .book:
            [
                "####...####",
                "#...#.#...#",
                "#....#....#",
                "#....#....#",
                "#....#....#",
                "#....#....#",
                "####.#.####",
                "....#.#....",
                ".....#.....",
            ]
        case .note:
            [
                "#########",
                "#.......#",
                "#.#####.#",
                "#.......#",
                "#.###...#",
                "#....####",
                "#....#.#.",
                "#....##..",
                "######...",
            ]
        case .text:
            [
                "###########",
                "...........",
                "#######....",
                "...........",
                "###########",
                "...........",
                "#########..",
                "...........",
                "#####......",
            ]
        case .scan:
            [
                "###.....###",
                "#.........#",
                "..#######..",
                "..#.....#..",
                "###########",
                "..#.....#..",
                "..#######..",
                "#.........#",
                "###.....###",
            ]
        }
    }
}

/// The heading of a section or a sheet in the display face. Dots are drawn at
/// one size, so the largest text sizes get real text.
struct DotMatrixHeading: View {
    let text: String
    var color: Color = LAMColor.textPrimary

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            Text(text)
                .font(LAMFont.heading)
                .foregroundStyle(color)
        } else {
            DotMatrixText(text: text, dotSize: 1.7, spacing: 0.65, color: color)
        }
    }
}
