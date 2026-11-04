import Foundation

/// Small block-level Markdown parser.
///
/// It intentionally supports only what a chat model realistically emits:
/// paragraphs, headings, bullet/numbered lists, quotes, fenced code and rules.
/// An unterminated fence is treated as a code block, so a partially streamed
/// answer still renders cleanly.
enum MarkdownParser {
    private enum ListKind: Equatable {
        case bullet
        case numbered
    }

    private struct ParsedListItem {
        let kind: ListKind
        let text: String
        let number: Int?
    }

    static func parse(_ source: String) -> [MarkdownBlock] {
        parse(source, startingAt: 0)
    }

    /// Parses `source` as a standalone fragment whose blocks continue the
    /// numbering started by `firstID`. The incremental renderer parses stable
    /// paragraphs and the live tail separately, so IDs must stay unique.
    static func parse(_ source: String, startingAt firstID: Int) -> [MarkdownBlock] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var index = 0

        func add(_ kind: MarkdownBlock.Kind) {
            blocks.append(MarkdownBlock(id: firstID + blocks.count, kind: kind))
        }

        func flushParagraph() {
            defer { paragraph.removeAll() }
            let text = paragraph
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                add(.paragraph(text))
            }
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code. Everything after the opening fence belongs to it
            // until a matching fence appears.
            if let fence = fenceOpening(trimmed) {
                flushParagraph()

                let info = String(trimmed.dropFirst(fence.count))
                    .trimmingCharacters(in: .whitespaces)
                let language = info
                    .split(whereSeparator: { $0.isWhitespace })
                    .first
                    .map(String.init)

                index += 1
                var code: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    if isFenceClosing(candidate, fence: fence) {
                        index += 1
                        break
                    }
                    code.append(lines[index])
                    index += 1
                }

                add(.code(language: language, code: code.joined(separator: "\n")))
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            if let heading = heading(trimmed) {
                flushParagraph()
                add(.heading(level: heading.level, text: heading.text))
                index += 1
                continue
            }

            if trimmed.hasPrefix("|"), index + 1 < lines.count,
                let parsedAlignments = tableAlignments(
                    lines[index + 1].trimmingCharacters(in: .whitespaces))
            {
                flushParagraph()

                let header = tableCells(trimmed)
                var alignments = parsedAlignments
                if alignments.count < header.count {
                    alignments += Array(
                        repeating: .leading, count: header.count - alignments.count)
                }
                alignments = Array(alignments.prefix(header.count))
                index += 2

                var rows: [[String]] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard candidate.hasPrefix("|"), tableAlignments(candidate) == nil else {
                        break
                    }

                    var cells = tableCells(candidate)
                    if cells.count < header.count {
                        cells += Array(repeating: "", count: header.count - cells.count)
                    }
                    rows.append(Array(cells.prefix(header.count)))
                    index += 1
                }

                add(.table(header: header, alignments: alignments, rows: rows))
                continue
            }

            if isThematicBreak(trimmed) {
                flushParagraph()
                add(.rule)
                index += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()

                var quoteLines: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard candidate.hasPrefix(">") else { break }

                    var content = candidate.dropFirst()
                    if content.hasPrefix(" ") {
                        content = content.dropFirst()
                    }
                    quoteLines.append(String(content))
                    index += 1
                }

                add(
                    .quote(
                        quoteLines.joined(separator: "\n")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                )
                continue
            }

            if let firstItem = listItem(trimmed) {
                flushParagraph()

                var items: [MarkdownBlock.Item] = []
                while index < lines.count {
                    // Loose lists put blank lines between items; skip them only
                    // when another item of the same kind follows.
                    var probe = index
                    while probe < lines.count,
                        lines[probe].trimmingCharacters(in: .whitespaces).isEmpty
                    {
                        probe += 1
                    }
                    guard probe < lines.count else { break }

                    let raw = lines[probe]
                    let candidate = raw.trimmingCharacters(in: .whitespaces)
                    guard let parsed = listItem(candidate), parsed.kind == firstItem.kind else {
                        break
                    }
                    index = probe

                    let indentation = raw.prefix { $0 == " " || $0 == "\t" }.count
                    var item = MarkdownBlock.Item(
                        id: items.count,
                        text: parsed.text,
                        depth: min(indentation / 2, 3),
                        number: parsed.number
                    )
                    index += 1

                    // Indented continuation lines belong to the same item.
                    while index < lines.count {
                        let next = lines[index]
                        let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                        if nextTrimmed.isEmpty || listItem(nextTrimmed) != nil
                            || heading(nextTrimmed) != nil || nextTrimmed.hasPrefix("```")
                        {
                            break
                        }
                        guard next.first == " " || next.first == "\t" else { break }

                        item.text += " " + nextTrimmed
                        index += 1
                    }

                    items.append(item)
                }

                add(firstItem.kind == .bullet ? .bulletList(items) : .numberedList(items))
                continue
            }

            paragraph.append(line)
            index += 1
        }

        flushParagraph()
        return blocks
    }

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }

        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }

        let text = rest.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (hashes, text)
    }

    /// The full run of backticks or tildes that opens a fence. The closing
    /// line has to use the same marker and be at least as long.
    static func fenceOpening(_ line: String) -> String? {
        guard let marker = line.first, marker == "`" || marker == "~" else { return nil }
        let run = line.prefix { $0 == marker }
        guard run.count >= 3 else { return nil }
        return String(run)
    }

    static func isFenceClosing(_ line: String, fence: String) -> Bool {
        guard let marker = fence.first else { return false }
        let run = line.prefix { $0 == marker }
        guard run.count >= fence.count else { return false }
        return line.dropFirst(run.count).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func listItem(_ line: String) -> ParsedListItem? {
        for marker in ["- ", "* ", "+ ", "• "] {
            guard line.hasPrefix(marker) else { continue }
            let text = String(line.dropFirst(marker.count))
                .trimmingCharacters(in: .whitespaces)
            return text.isEmpty
                ? nil
                : ParsedListItem(kind: .bullet, text: text, number: nil)
        }

        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }

        let rest = line.dropFirst(digits.count)
        guard let separator = rest.first, separator == "." || separator == ")" else {
            return nil
        }

        let afterSeparator = rest.dropFirst()
        guard afterSeparator.first == " " else { return nil }

        let text = afterSeparator.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return ParsedListItem(kind: .numbered, text: text, number: Int(digits))
    }

    private static func tableCells(_ line: String) -> [String] {
        var content = line.trimmingCharacters(in: .whitespaces)
        if content.hasPrefix("|") { content.removeFirst() }
        if content.hasSuffix("|"), !content.hasSuffix("\\|") { content.removeLast() }

        // Split on unescaped pipes only: `\|` is a literal pipe inside a cell.
        var cells: [String] = []
        var current = ""
        var escaped = false
        for character in content {
            if escaped {
                if character == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(character)
                }
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func tableAlignments(_ line: String) -> [MarkdownTableAlignment]? {
        let cells = tableCells(line)
        guard !cells.isEmpty, line.contains("|") else { return nil }

        var alignments: [MarkdownTableAlignment] = []
        for cell in cells {
            var body = cell.trimmingCharacters(in: .whitespaces)
            let hasLeadingColon = body.hasPrefix(":")
            let hasTrailingColon = body.hasSuffix(":")
            if hasLeadingColon { body.removeFirst() }
            if hasTrailingColon, !body.isEmpty { body.removeLast() }

            guard !body.isEmpty, body.allSatisfy({ $0 == "-" }) else { return nil }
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

    private static func isThematicBreak(_ line: String) -> Bool {
        let compact = line.filter { $0 != " " && $0 != "\t" }
        guard compact.count >= 3, let marker = compact.first else { return false }
        guard marker == "-" || marker == "*" || marker == "_" else { return false }
        return compact.allSatisfy { $0 == marker }
    }
}
