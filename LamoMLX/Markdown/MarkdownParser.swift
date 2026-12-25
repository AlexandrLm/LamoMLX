import Foundation

/// Small block-level Markdown parser.
///
/// It intentionally supports only what a chat model realistically emits:
/// paragraphs, ATX and setext headings, bullet and numbered lists (including
/// task items and bullets nested under numbered steps), quotes and GitHub
/// alerts, display math, tables, fenced code and rules. An unterminated fence
/// or formula is treated as complete up to the end of the text, so a
/// partially streamed answer still renders cleanly.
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

            // Display math. Like a fence, an unclosed formula runs to the end
            // of the text while the answer is still streaming.
            if let opening = mathOpening(trimmed) {
                flushParagraph()
                index += 1

                var body: [String] = []
                var trailing = ""
                if let close = opening.rest.range(of: opening.closer) {
                    body.append(String(opening.rest[..<close.lowerBound]))
                    trailing = String(opening.rest[close.upperBound...])
                } else {
                    body.append(String(opening.rest))
                    while index < lines.count {
                        let candidate = lines[index]
                        index += 1
                        if let close = candidate.range(of: opening.closer) {
                            body.append(String(candidate[..<close.lowerBound]))
                            trailing = String(candidate[close.upperBound...])
                            break
                        }
                        body.append(candidate)
                    }
                }

                let latex = body
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !latex.isEmpty {
                    add(.math(latex))
                }

                // `$$ x $$ where x …` keeps the explanation as ordinary text.
                let rest = trailing.trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty {
                    paragraph.append(rest)
                }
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

                if let first = quoteLines.first, let header = calloutHeader(first) {
                    let text = quoteLines.dropFirst()
                        .joined(separator: "\n")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    add(.callout(header.kind, title: header.title, text: text))
                    continue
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
                let baseIndent = indentationWidth(raw)

                // Indented lines after an item belong to it. The first
                // non-indented line, or any other block start, ends the item.
                func consumeContinuation() {
                    while index < lines.count {
                        let next = lines[index]
                        let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                        if nextTrimmed.isEmpty || startsBlock(nextTrimmed) { break }
                        guard next.first == " " || next.first == "\t" else { break }

                        items[items.count - 1].text += " " + nextTrimmed
                        index += 1
                    }
                }

                while index < lines.count {
                    // Loose lists put blank lines between items; skip them only
                    // when the list really continues after them.
                    var probe = index
                    while probe < lines.count,
                        lines[probe].trimmingCharacters(in: .whitespaces).isEmpty
                    {
                        probe += 1
                    }
                    guard probe < lines.count else { break }

                    let rawItem = lines[probe]
                    let candidate = rawItem.trimmingCharacters(in: .whitespaces)
                    let indentation = indentationWidth(rawItem)

                    guard let parsed = listItem(candidate) else {
                        // A second paragraph of the same item: blank line, then
                        // text indented deeper than the item's marker.
                        let itemIndent = indents.last ?? baseIndent
                        if probe > index, !items.isEmpty,
                            indentation >= 2, indentation > itemIndent,
                            !startsBlock(candidate)
                        {
                            items[items.count - 1].text += "\n" + candidate
                            index = probe + 1
                            consumeContinuation()
                            continue
                        }
                        break
                    }

                    // Another kind of marker only continues the list when it
                    // is nested: bullets under a numbered step are one list,
                    // a bullet list right after a numbered one is not.
                    guard parsed.kind == firstItem.kind || indentation > baseIndent else {
                        break
                    }
                    index = probe

                    // Depth comes from the indentation stack, so two or four
                    // spaces both mean one level instead of a skipped level.
                    while let last = indents.last, indentation < last {
                        indents.removeLast()
                    }
                    if indents.last == nil || indentation > indents.last! {
                        indents.append(indentation)
                    }
                    let depth = min(indents.count - 1, 3)

                    items.append(
                        MarkdownBlock.Item(
                            text: parsed.text,
                            depth: depth,
                            number: parsed.number,
                            checked: parsed.checked
                        )
                    )
                    index += 1
                    consumeContinuation()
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
