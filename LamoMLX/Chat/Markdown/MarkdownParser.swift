import Foundation

/// Small block-level Markdown parser.
///
/// It intentionally supports only what a chat model realistically emits:
/// paragraphs, ATX and setext headings, bullet and numbered lists (including
/// task items), quotes, tables, fenced code and rules. An unterminated fence is
/// treated as a code block, so a partially streamed answer still renders
/// cleanly.
enum MarkdownParser {
    private enum ListKind: Equatable {
        case bullet
        case numbered
    }

    private struct ParsedListItem {
        let kind: ListKind
        let text: String
        let number: Int?
        let checked: Bool?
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
            let raw = lines[index]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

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

            if index + 1 < lines.count,
                containsUnescapedPipe(trimmed),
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
                    guard containsUnescapedPipe(candidate), tableAlignments(candidate) == nil
                    else {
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

            // A paragraph directly followed by `===` or `---` is a setext
            // heading. It has to win over the thematic break.
            if !paragraph.isEmpty, let level = setextUnderline(trimmed) {
                let text = paragraph
                    .joined(separator: " ")
                    .trimmingCharacters(in: .whitespaces)
                paragraph.removeAll()
                if !text.isEmpty {
                    add(.heading(level: level, text: text))
                }
                index += 1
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
                var indents: [Int] = []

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

                    let rawItem = lines[probe]
                    let candidate = rawItem.trimmingCharacters(in: .whitespaces)
                    guard let parsed = listItem(candidate), parsed.kind == firstItem.kind else {
                        break
                    }
                    index = probe

                    // Depth comes from the indentation stack, so two or four
                    // spaces both mean one level instead of a skipped level.
                    let indentation = indentationWidth(rawItem)
                    while let last = indents.last, indentation < last {
                        indents.removeLast()
                    }
                    if indents.last == nil || indentation > indents.last! {
                        indents.append(indentation)
                    }
                    let depth = min(indents.count - 1, 3)

                    var item = MarkdownBlock.Item(
                        text: parsed.text,
                        depth: depth,
                        number: parsed.number,
                        checked: parsed.checked
                    )
                    index += 1

                    // Indented continuation lines belong to the same item.
                    while index < lines.count {
                        let next = lines[index]
                        let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                        if nextTrimmed.isEmpty || listItem(nextTrimmed) != nil
                            || heading(nextTrimmed) != nil
                            || fenceOpening(nextTrimmed) != nil
                            || nextTrimmed.hasPrefix(">")
                            || isThematicBreak(nextTrimmed)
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

            paragraph.append(raw)
            index += 1
        }

        flushParagraph()
        return blocks
    }

    // MARK: - Incremental parsing support

    /// True when a blank line does not end the surrounding list, so the
    /// incremental parser must not cut its stable prefix there.
    static func continuesAcrossBlankLine(
        previous: String,
        previousRaw: String,
        next: String
    ) -> Bool {
        if let previousItem = listItem(previous),
            let nextItem = listItem(next),
            previousItem.kind == nextItem.kind
        {
            return true
        }

        // An indented line right before the blank line is a list item's
        // continuation, so the next item still belongs to the same list.
        if previousRaw.first == " " || previousRaw.first == "\t",
            listItem(next) != nil
        {
            return true
        }

        return false
    }

    /// True when `previous` is a list item (or its continuation) whose list may
    /// still receive more items after a trailing blank line.
    static func endsOpenList(previous: String, previousRaw: String) -> Bool {
        if listItem(previous) != nil { return true }
        return previousRaw.first == " " || previousRaw.first == "\t"
    }

    // MARK: - Headings

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }

        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }

        var text = rest.trimmingCharacters(in: .whitespaces)

        // An optional closing sequence (`## Title ##`) is not part of the text.
        let closing = text.reversed().prefix { $0 == "#" }.count
        if closing > 0 {
            let body = String(text.dropLast(closing))
            if body.isEmpty {
                return nil
            }
            if body.last == " " || body.last == "\t" {
                text = body.trimmingCharacters(in: .whitespaces)
            }
        }

        guard !text.isEmpty else { return nil }
        return (hashes, text)
    }

    private static func setextUnderline(_ line: String) -> Int? {
        guard let marker = line.first, marker == "=" || marker == "-" else { return nil }
        guard line.allSatisfy({ $0 == marker }) else { return nil }
        return marker == "=" ? 1 : 2
    }

    // MARK: - Fences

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

    // MARK: - Lists

    private static func listItem(_ line: String) -> ParsedListItem? {
        for marker in ["- ", "* ", "+ ", "• "] {
            guard line.hasPrefix(marker) else { continue }
            return parsedListItem(
                kind: .bullet,
                text: String(line.dropFirst(marker.count)),
                number: nil
            )
        }

        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 9 else { return nil }

        let rest = line.dropFirst(digits.count)
        guard let separator = rest.first, separator == "." || separator == ")" else {
            return nil
        }

        let afterSeparator = rest.dropFirst()
        guard afterSeparator.first == " " else { return nil }

        return parsedListItem(
            kind: .numbered,
            text: String(afterSeparator),
            number: Int(digits)
        )
    }

    private static func parsedListItem(
        kind: ListKind,
        text: String,
        number: Int?
    ) -> ParsedListItem? {
        var body = text.trimmingCharacters(in: .whitespaces)
        var checked: Bool?

        if let task = taskState(body) {
            checked = task.checked
            body = task.text
        }

        guard !body.isEmpty || checked != nil else { return nil }
        return ParsedListItem(kind: kind, text: body, number: number, checked: checked)
    }

    /// `[ ]` / `[x]` right after a list marker marks a task item.
    private static func taskState(_ text: String) -> (checked: Bool, text: String)? {
        guard text.count >= 3, text.first == "[" else { return nil }
        let characters = Array(text.prefix(3))
        guard characters[2] == "]" else { return nil }

        let checked: Bool
        switch characters[1] {
        case " ": checked = false
        case "x", "X": checked = true
        default: return nil
        }

        let rest = text.dropFirst(3)
        if let first = rest.first, first != " " { return nil }
        return (checked, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func indentationWidth(_ line: String) -> Int {
        var width = 0
        for character in line {
            if character == " " {
                width += 1
            } else if character == "\t" {
                width += 4 - (width % 4)
            } else {
                break
            }
        }
        return width
    }

    // MARK: - Tables

    private static func tableCells(_ line: String) -> [String] {
        var content = line.trimmingCharacters(in: .whitespaces)
        if content.hasPrefix("|") {
            content.removeFirst()
        }
        if content.hasSuffix("|"), !content.hasSuffix("\\|") {
            content.removeLast()
        }

        var cells: [String] = []
        var current = ""
        var escaped = false
        var inCode = false

        for character in content {
            if escaped {
                if character == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(character)
                }
                escaped = false
                continue
            }

            switch character {
            case "\\":
                escaped = true
            case "`":
                inCode.toggle()
                current.append(character)
            case "|" where !inCode:
                cells.append(normalizedCellText(current))
                current = ""
            default:
                current.append(character)
            }
        }

        if escaped { current.append("\\") }
        cells.append(normalizedCellText(current))
        return cells
    }

    private static func normalizedCellText(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespaces)
        for tag in ["<br />", "<br/>", "<br>"] {
            value = value.replacingOccurrences(of: tag, with: "\n", options: .caseInsensitive)
        }
        return value
    }

    private static func tableAlignments(_ line: String) -> [MarkdownTableAlignment]? {
        guard containsUnescapedPipe(line) else { return nil }

        let cells = tableCells(line)
        guard !cells.isEmpty else { return nil }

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

    private static func containsUnescapedPipe(_ line: String) -> Bool {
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

    // MARK: - Rules

    private static func isThematicBreak(_ line: String) -> Bool {
        let compact = line.filter { $0 != " " && $0 != "\t" }
        guard compact.count >= 3, let marker = compact.first else { return false }
        guard marker == "-" || marker == "*" || marker == "_" else { return false }
        return compact.allSatisfy { $0 == marker }
    }
}
