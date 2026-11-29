import Foundation

/// Table scanning for the block parser.
///
/// Cells are split on unescaped pipes that are outside inline code, so
/// `` `a | b` `` stays one cell. A table ends at a blank line or at the first
/// line that starts another block.
enum MarkdownTableParser {
    struct Parsed {
        let table: MarkdownTable
        let nextIndex: Int
    }

    static func parse(
        _ lines: [String], startingAt index: Int, trimmedHeader: String
    ) -> Parsed? {
        // Most prose has no pipe byte at all. Only table candidates need
        // the character scan that checks for escaping.
        guard index + 1 < lines.count, trimmedHeader.utf8.contains(0x7C),
            containsUnescapedPipe(trimmedHeader)
        else { return nil }

        let delimiterLine = trimmed(lines[index + 1])
        guard let parsedAlignments = alignments(delimiterLine) else { return nil }

        let header = cells(trimmedHeader)
        guard !header.isEmpty, header.contains(where: { !$0.isEmpty }) else {
            return nil
        }

        var columnAlignments = parsedAlignments
        if columnAlignments.count < header.count {
            columnAlignments += Array(
                repeating: .leading,
                count: header.count - columnAlignments.count
            )
        }
        columnAlignments = Array(columnAlignments.prefix(header.count))

        var rows: [[String]] = []
        var cursor = index + 2

        while cursor < lines.count {
            let candidate = trimmed(lines[cursor])
            guard !candidate.isEmpty, containsUnescapedPipe(candidate) else {
                break
            }

            // A repeated delimiter row is never data; the table already ended.
            guard Self.alignments(candidate) == nil else { break }

            // Pipes inside a heading, quote, list or fence should not be
            // swallowed as table cells.
            guard !startsAnotherBlock(candidate) else { break }

            var cells = cells(candidate)
            if cells.count < header.count {
                cells += Array(repeating: "", count: header.count - cells.count)
            }
            rows.append(Array(cells.prefix(header.count)))
            cursor += 1
        }

        return Parsed(
            table: MarkdownTable(
                header: header,
                alignments: columnAlignments,
                rows: rows
            ),
            nextIndex: cursor
        )
    }

    // MARK: - Cells

    /// Splits one row. A leading and trailing pipe are optional, escaped pipes
    /// stay literal, and pipes inside code spans do not split cells.
    static func cells(_ line: String) -> [String] {
        var content = line.trimmingCharacters(in: .whitespaces)

        if content.hasPrefix("|") {
            content.removeFirst()
        }
        if content.hasSuffix("|"), !content.hasSuffix("\\|") {
            content.removeLast()
        }

        let characters = Array(content)
        var cells: [String] = []
        var current = ""
        var escaped = false
        var codeDelimiterLength = 0
        var offset = 0

        while offset < characters.count {
            let character = characters[offset]

            if escaped {
                if character == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(character)
                }
                escaped = false
                offset += 1
                continue
            }

            if character == "\\" {
                escaped = true
                offset += 1
                continue
            }

            if character == "`" {
                var run = 1
                while offset + run < characters.count,
                    characters[offset + run] == "`"
                {
                    run += 1
                }

                if codeDelimiterLength == 0 {
                    codeDelimiterLength = run
                } else if codeDelimiterLength == run {
                    codeDelimiterLength = 0
                }

                current.append(String(repeating: "`", count: run))
                offset += run
                continue
            }

            if character == "|", codeDelimiterLength == 0 {
                cells.append(normalizedCellText(current))
                current = ""
            } else {
                current.append(character)
            }
            offset += 1
        }

        if escaped {
            current.append("\\")
        }
        cells.append(normalizedCellText(current))
        return cells
    }

    private static func normalizedCellText(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespaces)

        // Chat models use HTML line breaks inside cells more often than long
        // wrapped prose; the renderer turns them into real line breaks.
        for tag in ["<br />", "<br/>", "<br>"] {
            value = value.replacingOccurrences(
                of: tag,
                with: "\n",
                options: .caseInsensitive
            )
        }
        return value
    }

    // MARK: - Alignment

    static func alignments(_ line: String) -> [MarkdownTableAlignment]? {
        guard containsUnescapedPipe(line) else { return nil }

        let cells = cells(line)
        guard !cells.isEmpty else { return nil }

        var alignments: [MarkdownTableAlignment] = []
        for cell in cells {
            var body = cell.trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { return nil }

            let hasLeadingColon = body.hasPrefix(":")
            let hasTrailingColon = body.hasSuffix(":")
            if hasLeadingColon { body.removeFirst() }
            if hasTrailingColon, !body.isEmpty { body.removeLast() }

            guard !body.isEmpty, body.allSatisfy({ $0 == "-" }) else {
                return nil
            }

            if hasLeadingColon, hasTrailingColon {
                alignments.append(.center)
            } else if hasTrailingColon {
                alignments.append(.trailing)
            } else {
                alignments.append(.leading)
            }
        }
        return alignments
    }

    // MARK: - Helpers

    static func containsUnescapedPipe(_ line: String) -> Bool {
        var escaped = false
        for character in line {
            if escaped {
                escaped = false
                continue
            }
            if character == "\\" {
                escaped = true
                continue
            }
            if character == "|" { return true }
        }
        return false
    }

    private static func startsAnotherBlock(_ line: String) -> Bool {
        MarkdownParser.heading(line) != nil
            || MarkdownParser.fenceOpening(line) != nil
            || line.hasPrefix(">")
            || MarkdownParser.isThematicBreak(line)
            || MarkdownParser.listItem(line) != nil
    }

    private static func trimmed(_ line: String) -> String {
        line.trimmingCharacters(in: .whitespaces)
    }
}
