import Foundation

/// Turns Markdown or plain text into blocks. Markdown structure is explicit;
/// plain text gets headings from conservative heuristics (a short line without
/// final punctuation that stands alone, or a numbered heading like "2.1 Итоги").
nonisolated enum TextStructureParser {
    ///
    /// `linesAreParagraphs`: the text has no wrapped lines. Decided from the
    /// text itself when it is not known.
    static func parse(
        _ text: String, isMarkdown: Bool, page: Int? = nil, linesAreParagraphs: Bool? = nil
    ) -> [SourceBlock] {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        let linesAreParagraphs =
            !isMarkdown && (linesAreParagraphs ?? Self.linesAreParagraphs(lines))

        var blocks: [SourceBlock] = []
        var paragraph: [String] = []
        var index = 0

        func flushParagraph() {
            let joined = joinLines(paragraph)
            paragraph.removeAll()
            guard !joined.isEmpty else { return }
            blocks.append(SourceBlock(kind: .paragraph, text: joined, page: page))
        }

        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)

            // Fenced code: kept verbatim, never merged with prose.
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flushParagraph()
                let fence = String(line.prefix(3))
                var code: [String] = []
                index += 1
                while index < lines.count,
                    !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(fence)
                {
                    code.append(lines[index])
                    index += 1
                }
                index += 1
                let body = code.joined(separator: "\n")
                    .trimmingCharacters(in: .newlines)
                if !body.isEmpty {
                    blocks.append(SourceBlock(kind: .code, text: body, page: page))
                }
                continue
            }

            if line.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            // ATX heading.
            if let heading = markdownHeading(line) {
                flushParagraph()
                blocks.append(
                    SourceBlock(
                        kind: .heading, level: heading.level, text: heading.text, page: page))
                index += 1
                continue
            }

            // Setext heading: a line underlined with === or ---.
            if isMarkdown, paragraph.isEmpty, index + 1 < lines.count {
                let next = lines[index + 1].trimmingCharacters(in: .whitespaces)
                if next.count >= 3, next.allSatisfy({ $0 == "=" }) || next.allSatisfy({ $0 == "-" }) {
                    blocks.append(
                        SourceBlock(
                            kind: .heading, level: next.first == "=" ? 1 : 2,
                            text: line, page: page))
                    index += 2
                    continue
                }
            }

            // Pipe table: consecutive lines that start with "|" or contain
            // at least two pipes.
            if isTableRow(line) {
                flushParagraph()
                var rows: [String] = []
                while index < lines.count {
                    let row = lines[index].trimmingCharacters(in: .whitespaces)
                    guard isTableRow(row) else { break }
                    rows.append(row)
                    index += 1
                }
                if rows.count >= 2 {
                    blocks.append(
                        SourceBlock(kind: .table, text: rows.joined(separator: "\n"), page: page))
                } else {
                    paragraph.append(contentsOf: rows)
                }
                continue
            }

            if let item = listItem(line) {
                flushParagraph()
                var text = item
                index += 1
                // Continuation lines of the same item are indented.
                while index < lines.count {
                    let next = lines[index]
                    let trimmed = next.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty, next.hasPrefix("  ") || next.hasPrefix("\t"),
                        listItem(trimmed) == nil
                    else { break }
                    text += " " + trimmed
                    index += 1
                }
                blocks.append(SourceBlock(kind: .listItem, text: text, page: page))
                continue
            }

            if !isMarkdown, paragraph.isEmpty,
                let level = plainHeadingLevel(line, next: nextNonEmpty(lines, after: index))
            {
                blocks.append(SourceBlock(kind: .heading, level: level, text: line, page: page))
                index += 1
                continue
            }

            paragraph.append(line)
            index += 1
            if linesAreParagraphs { flushParagraph() }
        }
        flushParagraph()
        return blocks
    }

    /// Wrapped text has lines of about the same, moderate length. A line much
    /// longer than that was never wrapped, so line breaks end paragraphs.
    static func linesAreParagraphs(_ lines: [String]) -> Bool {
        let long = lines.filter { $0.count > 200 }.count
        return long > 0 && long * 20 >= lines.count
    }

    // MARK: - Line classification

    static func markdownHeading(_ line: String) -> (level: Int, text: String)? {
        guard line.hasPrefix("#") else { return nil }
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (hashes, text)
    }

    static func isTableRow(_ line: String) -> Bool {
        guard line.contains("|") else { return false }
        if line.hasPrefix("|") { return true }
        return line.filter { $0 == "|" }.count >= 2
    }

    /// "- x", "* x", "• x", "1. x", "1) x", "а) x".
    static func listItem(_ line: String) -> String? {
        for marker in ["- ", "* ", "• ", "– ", "— ", "+ "] where line.hasPrefix(marker) {
            let text = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : line
        }
        let prefix = line.prefix(5)
        if let dot = prefix.firstIndex(where: { $0 == "." || $0 == ")" }) {
            let marker = line[..<dot]
            let isNumber = !marker.isEmpty && marker.allSatisfy(\.isNumber)
            let isLetter = marker.count == 1 && marker.first?.isLetter == true
                && line[dot] == ")"
            let after = line.index(after: dot)
            if (isNumber || isLetter), after < line.endIndex, line[after] == " " {
                // "2.1 Итоги" is a numbered heading, not a list item; the
                // caller decides that from context.
                return line
            }
        }
        return nil
    }

    /// Plain text has no markup, so only clear headings are accepted: short,
    /// no final punctuation, and either numbered ("1.2 Методика"), all caps,
    /// or followed by a blank line and a longer paragraph.
    static func plainHeadingLevel(_ line: String, next: String?) -> Int? {
        guard line.count <= 90, line.count >= 2 else { return nil }
        guard let last = line.last, !".,;:!?…".contains(last) else { return nil }
        let words = line.split(separator: " ")
        guard words.count <= 12 else { return nil }

        if let number = numberedHeadingDepth(line) {
            return min(number, 4)
        }
        let letters = line.filter(\.isLetter)
        if letters.count >= 4, letters == letters.uppercased(), letters != letters.lowercased() {
            return 1
        }
        if let next, next.count > max(120, line.count * 3), line.first?.isUppercase == true {
            return 2
        }
        return nil
    }

    /// "3 Итоги" → 1, "3.2 Итоги" → 2, "3.2.1. Итоги" → 3.
    static func numberedHeadingDepth(_ line: String) -> Int? {
        let head = line.prefix(while: { $0.isNumber || $0 == "." })
        guard !head.isEmpty, head.first?.isNumber == true else { return nil }
        let rest = line.dropFirst(head.count)
        guard rest.first == " ", rest.dropFirst().first?.isLetter == true else { return nil }
        let parts = head.split(separator: ".").filter { !$0.isEmpty }
        guard parts.allSatisfy({ $0.count <= 3 }) else { return nil }
        return parts.count
    }

    private static func nextNonEmpty(_ lines: [String], after index: Int) -> String? {
        var cursor = index + 1
        while cursor < lines.count {
            let line = lines[cursor].trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { return line }
            cursor += 1
        }
        return nil
    }

    /// Joins wrapped lines of one paragraph and undoes end-of-line hyphenation.
    static func joinLines(_ lines: [String]) -> String {
        var result = ""
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if result.isEmpty {
                result = trimmed
            } else if result.hasSuffix("-"), result.count >= 2,
                result.dropLast().last?.isLetter == true,
                trimmed.first?.isLowercase == true
            {
                result.removeLast()
                result += trimmed
            } else {
                result += " " + trimmed
            }
        }
        return result
    }
}
