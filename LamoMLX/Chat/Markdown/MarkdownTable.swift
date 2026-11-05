/// A parsed table. Cells stay raw Markdown so the renderer can apply inline
/// formatting; alignment comes from the delimiter row.
struct MarkdownTable: Equatable, Sendable {
    let header: [String]
    let alignments: [MarkdownTableAlignment]
    let rows: [[String]]

    var columnCount: Int { header.count }
    var rowCount: Int { rows.count }
    var isEmpty: Bool { rows.isEmpty }

    func alignment(at column: Int) -> MarkdownTableAlignment {
        guard column >= 0, column < alignments.count else { return .leading }
        return alignments[column]
    }

    func title(at column: Int) -> String {
        guard column >= 0, column < header.count else { return "" }
        return header[column]
    }

    /// Safe access for ragged input: models often emit rows with a missing
    /// trailing cell, and a table must not crash because of it.
    func value(row: Int, column: Int) -> String {
        guard rows.indices.contains(row), column >= 0, column < columnCount else {
            return ""
        }
        let cells = rows[row]
        guard column < cells.count else { return "" }
        return cells[column]
    }
}

enum MarkdownTableAlignment: Equatable, Sendable {
    case leading
    case center
    case trailing
}
