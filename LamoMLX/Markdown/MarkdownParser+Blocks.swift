import Foundation

// MARK: - Headings and rules

extension MarkdownParser {
    static func heading(_ line: String) -> (level: Int, text: String)? {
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

    static func setextUnderline(_ line: String) -> Int? {
        guard let marker = line.first, marker == "=" || marker == "-" else { return nil }
        guard line.allSatisfy({ $0 == marker }) else { return nil }
        return marker == "=" ? 1 : 2
    }

    static func isThematicBreak(_ line: String) -> Bool {
        let content = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let marker = content.first,
            marker == "-" || marker == "*" || marker == "_"
        else { return false }

        var count = 0
        for character in content where character != " " && character != "\t" {
            guard character == marker else { return false }
            count += 1
        }
        return count >= 3
    }
}

// MARK: - Fences

extension MarkdownParser {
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

    /// Reads `path="src/app.js"` (or `file=`) from a fence info line. The value
    /// may be double-quoted, single-quoted or unquoted.
    static func filePath(in info: String) -> String? {
        let pattern = #"(?:^|\s)(?:path|file)\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s]+))"#
        guard
            let regex = try? NSRegularExpression(
                pattern: pattern,
                options: [.caseInsensitive])
        else { return nil }

        let fullRange = NSRange(info.startIndex..<info.endIndex, in: info)
        guard let match = regex.firstMatch(in: info, range: fullRange) else {
            return nil
        }

        for group in 1...3 {
            guard let range = Range(match.range(at: group), in: info) else {
                continue
            }
            let value = String(info[range]).trimmingCharacters(in: .whitespaces)
            if !value.isEmpty { return value }
        }

        return nil
    }
}

// MARK: - Display math

extension MarkdownParser {
    struct MathOpening {
        /// `$$` or `\]`.
        let closer: String
        /// Everything after the opening delimiter on the same line.
        let rest: Substring
    }

    /// Recognizes a line that opens display math: `$$` or `\[`.
    ///
    /// `$$` is also how people write sums of money, so an opening line with
    /// text after it and no closing `$$` only counts when the text looks like
    /// LaTeX. A bare `$$` line always opens a formula.
    static func mathOpening(_ line: String) -> MathOpening? {
        let opening: MathOpening
        if line.hasPrefix("$$") {
            let rest = line.dropFirst(2)
            guard rest.first != "$" else { return nil }
            opening = MathOpening(closer: "$$", rest: rest)
        } else if line.hasPrefix("\\[") {
            opening = MathOpening(closer: "\\]", rest: line.dropFirst(2))
        } else {
            return nil
        }

        let content = opening.rest.trimmingCharacters(in: .whitespaces)
        if content.isEmpty || opening.rest.contains(opening.closer) {
            return opening
        }
        return looksLikeLaTeX(content) ? opening : nil
    }

    /// True when a display formula is still open after `line`.
    static func mathStaysOpen(_ opening: MathOpening) -> Bool {
        !opening.rest.contains(opening.closer)
    }

    static func looksLikeLaTeX(_ text: some StringProtocol) -> Bool {
        text.contains { "\\^_{}=".contains($0) }
    }
}

// MARK: - Callouts and block starts

extension MarkdownParser {
    /// `[!NOTE]` or `[!WARNING] Custom title` on the first line of a quote.
    static func calloutHeader(_ line: String) -> (kind: MarkdownCallout, title: String?)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[!"), let close = trimmed.firstIndex(of: "]") else {
            return nil
        }
        let marker = String(trimmed[...close])
        guard let kind = MarkdownCallout(marker: marker) else { return nil }

        let title = trimmed[trimmed.index(after: close)...]
            .trimmingCharacters(in: .whitespaces)
        return (kind, title.isEmpty ? nil : title)
    }

    /// True when `line` (trimmed) starts a block of its own and therefore can
    /// not continue a list item.
    static func startsBlock(_ line: String) -> Bool {
        listItem(line) != nil
            || heading(line) != nil
            || fenceOpening(line) != nil
            || mathOpening(line) != nil
            || line.hasPrefix(">")
            || line.hasPrefix("|")
            || isThematicBreak(line)
    }
}
