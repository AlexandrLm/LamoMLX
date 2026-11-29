import Foundation

/// Small block-level Markdown parser.
///
/// It intentionally supports only what a chat model realistically emits:
/// paragraphs, ATX and setext headings, bullet and numbered lists (including
/// task items), quotes, tables, fenced code and rules. An unterminated fence is
/// treated as a code block, so a partially streamed answer still renders
/// cleanly.
///
/// The scanner lives here; syntax details are split into `MarkdownParser+Blocks`,
/// `MarkdownParser+Lists` and `MarkdownTableParser` so the streaming loop stays
/// readable.
enum MarkdownParser {
    static func parse(_ source: String) -> [MarkdownBlock] {
        parse(source, startingAt: 0)
    }

    /// Parses `source` as a standalone fragment whose blocks continue the
    /// numbering started by `firstID`. The incremental renderer parses stable
    /// paragraphs and the live tail separately, so IDs must stay unique.
    static func parse(_ source: String, startingAt firstID: Int) -> [MarkdownBlock] {
        let normalized = if source.utf8.contains(0x0D) {
            source
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
        } else {
            source
        }
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var index = 0

        func add(_ kind: MarkdownBlock.Kind, filePath: String? = nil) {
            blocks.append(
                MarkdownBlock(
                    id: firstID + blocks.count,
                    kind: kind,
                    filePath: filePath))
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
                let fencePath = filePath(in: info)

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

                add(
                    .code(language: language, code: code.joined(separator: "\n")),
                    filePath: fencePath)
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

            if let parsed = MarkdownTableParser.parse(
                lines, startingAt: index, trimmedHeader: trimmed)
            {
                flushParagraph()
                add(.table(parsed.table))
                index = parsed.nextIndex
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
}
