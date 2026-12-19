import Foundation

/// A Hugging Face model card README, converted to the Markdown subset the app
/// renders, with a short plain-text teaser for the detail screen.
nonisolated struct HFReadmeDocument: Sendable, Equatable {
    let markdown: String
    let preview: String
    let isTruncated: Bool
}

/// Result of loading a model card README. Missing and failed stay separate so
/// the card can tell "no README" from "no network".
nonisolated enum HFReadmeResult: Sendable {
    case available(HFReadmeDocument)
    case missing
    case failed
}

/// Converts a raw Hugging Face model card into app Markdown.
///
/// Model cards mix Markdown with HTML: banners, badge links, layout tables,
/// `<details>` blocks and `<hr>` dividers. The chat renderer understands only
/// standard Markdown blocks, so HTML structures are translated here. Fenced
/// code blocks and inline code stay untouched, so literal tags such as
/// `<think>` inside examples do not disappear.
nonisolated enum HFReadmeFormatter {
    static let maxCharacters = 36_000

    static func format(_ raw: String, baseURL: URL?) -> HFReadmeDocument {
        let normalized = normalizeNewlines(raw)
        let body = stripFrontMatter(normalized)
        let converted = convertMarkdownAware(body, baseURL: baseURL)
        let cleaned = tidy(converted)
        let (markdown, truncated) = truncate(cleaned, limit: maxCharacters)
        return HFReadmeDocument(
            markdown: markdown,
            preview: previewText(from: markdown),
            isTruncated: truncated
        )
    }

    // MARK: - Front matter and fences

    private static func normalizeNewlines(_ text: String) -> String {
        var value = text
        if value.hasPrefix("\u{FEFF}") {
            value.removeFirst()
        }
        return value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func stripFrontMatter(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard let first = lines.first?.trimmingCharacters(in: .whitespaces),
            first == "---" || first == "+++"
        else { return text }
        let marker = first
        guard
            let end = lines.dropFirst().firstIndex(where: {
                $0.trimmingCharacters(in: .whitespaces) == marker
            })
        else { return text }
        lines = Array(lines[(end + 1)...])
        return lines.joined(separator: "\n")
    }

    private static func convertMarkdownAware(_ text: String, baseURL: URL?) -> String {
        var result: [String] = []
        var buffer: [String] = []
        var fence: (marker: Character, count: Int)?

        func flush() {
            guard !buffer.isEmpty else { return }
            result.append(convertHTMLBlock(buffer.joined(separator: "\n"), baseURL: baseURL))
            buffer.removeAll(keepingCapacity: true)
        }

        for line in text.components(separatedBy: "\n") {
            if let open = fence {
                result.append(line)
                if isClosingFence(line, marker: open.marker, count: open.count) {
                    fence = nil
                }
                continue
            }
            if let open = openingFence(line) {
                flush()
                result.append(line)
                fence = open
                continue
            }
            buffer.append(line)
        }
        flush()
        return result.joined(separator: "\n")
    }

    private static func openingFence(_ line: String) -> (marker: Character, count: Int)? {
        let leadingSpaces = line.prefix(while: { $0 == " " }).count
        guard leadingSpaces <= 3 else { return nil }
        let trimmed = line.dropFirst(leadingSpaces)
        guard let marker = trimmed.first, marker == "`" || marker == "~" else { return nil }
        let count = trimmed.prefix(while: { $0 == marker }).count
        guard count >= 3 else { return nil }
        let info = trimmed.dropFirst(count)
        if marker == "`", info.contains("`") { return nil }
        return (marker, count)
    }

    private static func isClosingFence(
        _ line: String, marker: Character, count: Int
    ) -> Bool {
        let leadingSpaces = line.prefix(while: { $0 == " " }).count
        guard leadingSpaces <= 3 else { return false }
        let trimmed = line.dropFirst(leadingSpaces)
        let run = trimmed.prefix(while: { $0 == marker }).count
        guard run >= count else { return false }
        return trimmed.dropFirst(run).allSatisfy({ $0 == " " || $0 == "\t" })
    }

    // MARK: - HTML to Markdown

    private static func convertHTMLBlock(_ input: String, baseURL: URL?) -> String {
        guard !input.isEmpty else { return input }
        var text = input

        // Comments, scripts and style blocks never belong in a model card view.
        text = replacing("<!--[\\s\\S]*?-->", in: text) { _, _ in "" }
        text = replacing("<script\\b[^>]*>[\\s\\S]*?</script>", in: text) { _, _ in "" }
        text = replacing("<style\\b[^>]*>[\\s\\S]*?</style>", in: text) { _, _ in "" }

        var blocks: [String] = []
        var inlineSpans: [String] = []

        // Keep existing Markdown code spans intact across tag stripping.
        text = protectMarkdownCodeSpans(
            in: text, storage: &inlineSpans, open: "\u{F0010}", close: "\u{F0011}")

        text = replacing("<pre\\b[^>]*>([\\s\\S]*?)</pre\\s*>", in: text) { match, source in
            let raw = group(match, 1, in: source)
            let decoded = decodeEntities(stripTags(raw))
            let fence = fenceFor(decoded)
            let content = decoded.trimmingCharacters(in: .newlines)
            blocks.append("\(fence)\n\(content)\n\(fence)")
            return "\u{F0020}\(blocks.count - 1)\u{F0021}"
        }

        text = replacing("<table\\b[^>]*>([\\s\\S]*?)</table\\s*>", in: text) { match, source in
            let raw = group(match, 0, in: source)
            let table = convertTable(raw, baseURL: baseURL)
            guard !table.isEmpty else { return "" }
            blocks.append(table)
            return "\u{F0020}\(blocks.count - 1)\u{F0021}"
        }

        text = replacing("<h([1-6])\\b[^>]*>", in: text) { match, source in
            let level = Int(group(match, 1, in: source)) ?? 1
            return "\n\n" + String(repeating: "#", count: level) + " "
        }
        text = replacing("</h[1-6]\\s*>", in: text) { _, _ in "\n\n" }
        text = replacing("<summary\\b[^>]*>([\\s\\S]*?)</summary\\s*>", in: text) {
            match, source in
            let inner = convertInlineCore(group(match, 1, in: source))
                .replacingOccurrences(of: "**", with: "")
            guard !inner.isEmpty else { return "\n\n" }
            return "\n\n### \(inner)\n\n"
        }
        text = replacing("</?details\\b[^>]*>", in: text) { _, _ in "\n\n" }
        text = replacing("<hr\\b[^>]*>", in: text) { _, _ in "\n\n---\n\n" }
        text = replacing("<br\\b[^>]*>", in: text) { _, _ in "\n" }
        text = replacing("<img\\b[^>]*>", in: text) { _, _ in "" }
        text = replacing("<li\\b[^>]*>", in: text) { _, _ in "\n- " }
        text = replacing("</li\\s*>", in: text) { _, _ in "\n" }
        text = replacing("</?p\\b[^>]*>", in: text) { _, _ in "\n\n" }
                text = replacing("</?(?:div|section|article|header|footer|main|nav|aside|figure|figcaption|blockquote|center|ul|ol|dl|dt|dd|thead|tbody|tfoot|caption)\\b[^>]*>",
            in: text
        ) { _, _ in "\n" }

        // GitHub callouts read as plain quotes in the app; keep the label.
        text = replacing(
            "(?m)^([ \\t]*>[ \\t]*)\\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\\]",
            in: text
        ) { match, source in
            let prefix = group(match, 1, in: source)
            let kind = group(match, 2, in: source).lowercased()
            let label: String
            switch kind {
            case "tip": label = "Tip"
            case "important": label = "Important"
            case "warning": label = "Warning"
            case "caution": label = "Caution"
            default: label = "Note"
            }
            return "\(prefix)**\(label):**"
        }

        text = convertInlineHTML(text, baseURL: baseURL)
        text = restorePlaceholders(
            in: text, storage: blocks, open: "\u{F0020}", close: "\u{F0021}")
        text = restorePlaceholders(
            in: text, storage: inlineSpans, open: "\u{F0010}", close: "\u{F0011}")
        return text
    }

    private static func convertTable(_ tableHTML: String, baseURL: URL?) -> String {
        var rows: [[String]] = []
        _ = replacing("<tr\\b[^>]*>([\\s\\S]*?)</tr\\s*>", in: tableHTML) { match, source in
            let rowHTML = group(match, 1, in: source)
            var cells: [String] = []
            _ = replacing("<(t[hd])\\b[^>]*>([\\s\\S]*?)</\\1\\s*>", in: rowHTML) {
                cellMatch, cellSource in
                let raw = group(cellMatch, 2, in: cellSource)
                cells.append(convertTableCell(raw, baseURL: baseURL))
                return ""
            }
            rows.append(cells)
            return ""
        }

        let nonEmptyRows = rows.filter { row in
            row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        }
        guard let firstRow = nonEmptyRows.first else { return "" }
        let columnCount = min(max(nonEmptyRows.map(\.count).max() ?? 1, 1), 12)

        func padded(_ row: [String]) -> [String] {
            var cells = Array(row.prefix(columnCount))
            if cells.count < columnCount {
                cells += Array(repeating: "", count: columnCount - cells.count)
            }
            return cells
        }

        let header = padded(firstRow)
        let body = nonEmptyRows.dropFirst().map(padded).filter { row in
            row.contains(where: { !$0.isEmpty })
        }

        var lines = [
            "| " + header.joined(separator: " | ") + " |",
            "| " + Array(repeating: "---", count: columnCount).joined(separator: " | ") + " |",
        ]
        for row in body {
            lines.append("| " + row.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }

    private static func convertTableCell(_ raw: String, baseURL: URL?) -> String {
        let converted = convertInlineHTML(raw, baseURL: baseURL, singleLine: true)
        let trimmed = converted.trimmingCharacters(in: .whitespacesAndNewlines)
        return escapePipes(trimmed)
    }

    private static func convertInlineHTML(
        _ input: String,
        baseURL: URL?,
        singleLine: Bool = false
    ) -> String {
        var text = input
        var codeSpans: [String] = []
        let brToken = "\u{F0004}"

        if singleLine {
            text = replacing("<br\\b[^>]*>", in: text) { _, _ in brToken }
        } else {
            text = replacing("<br\\b[^>]*>", in: text) { _, _ in "\n" }
        }

        // Badge and banner images carry no useful text; remove them before
        // links so image-only anchors collapse too. Markdown badge images use
        // the same idea with nested brackets.
        text = replacing("<img\\b[^>]*>", in: text) { _, _ in "" }
        text = replacing("\\[!\\[([^\\]]*)\\]\\([^)]*\\)\\]\\(([^)]*)\\)", in: text) {
            match, source in
            let alt = collapseWhitespace(
                decodeEntities(stripTags(group(match, 1, in: source))))
            guard !alt.isEmpty else { return "" }
            guard let url = resolvedLink(group(match, 2, in: source), baseURL: baseURL) else {
                return alt
            }
            return "[\(alt)](\(url))"
        }
        text = replacing("!\\[([^\\]]*)\\]\\([^)]*\\)", in: text) { _, _ in "" }

        text = replacing("<code\\b[^>]*>([\\s\\S]*?)</code\\s*>", in: text) {
            match, source in
            let raw = group(match, 1, in: source)
            let content = collapseWhitespace(decodeEntities(stripTags(raw)))
            guard !content.isEmpty else { return "" }
            codeSpans.append(markdownCodeSpan(content))
            return "\u{F0030}\(codeSpans.count - 1)\u{F0031}"
        }

        text = replacing("<a\\b([^>]*)>([\\s\\S]*?)</a\\s*>", in: text) { match, source in
            let attributes = group(match, 1, in: source)
            let innerRaw = group(match, 2, in: source)
            let inner = convertInlineCore(innerRaw)
            guard !inner.isEmpty else { return "" }
            guard let href = attribute("href", in: attributes),
                let url = resolvedLink(href, baseURL: baseURL)
            else { return inner }
            return "[\(inner)](\(url))"
        }

        text = replacing("<(?:strong|b)\\b[^>]*>", in: text) { _, _ in "**" }
        text = replacing("</(?:strong|b)\\s*>", in: text) { _, _ in "**" }
        text = replacing("<(?:em|i)\\b[^>]*>", in: text) { _, _ in "*" }
        text = replacing("</(?:em|i)\\s*>", in: text) { _, _ in "*" }
        text = replacing("<(?:del|s|strike)\\b[^>]*>", in: text) { _, _ in "~~" }
        text = replacing("</(?:del|s|strike)\\s*>", in: text) { _, _ in "~~" }
        text = replacing("<kbd\\b[^>]*>", in: text) { _, _ in "`" }
        text = replacing("</kbd\\s*>", in: text) { _, _ in "`" }
        text = replacing("<sup\\b[^>]*>", in: text) { _, _ in "^" }
        text = replacing("</sup\\s*>", in: text) { _, _ in "" }
        text = stripTags(text)
        text = decodeEntities(text)

        if singleLine {
            text = collapseWhitespace(text)
            text = text.replacingOccurrences(of: " \(brToken)", with: brToken)
            text = text.replacingOccurrences(of: "\(brToken) ", with: brToken)
            text = text.replacingOccurrences(of: brToken, with: "<br>")
        } else {
            text = text.replacingOccurrences(of: "\u{00A0}", with: " ")
        }

        return restorePlaceholders(
            in: text, storage: codeSpans, open: "\u{F0030}", close: "\u{F0031}")
    }

    private static func convertInlineCore(_ input: String) -> String {
        var text = input
        text = replacing("<img\\b[^>]*>", in: text) { _, _ in "" }
        text = replacing("<(?:strong|b)\\b[^>]*>", in: text) { _, _ in "**" }
        text = replacing("</(?:strong|b)\\s*>", in: text) { _, _ in "**" }
        text = replacing("<(?:em|i)\\b[^>]*>", in: text) { _, _ in "*" }
        text = replacing("</(?:em|i)\\s*>", in: text) { _, _ in "*" }
        text = replacing("<(?:del|s|strike)\\b[^>]*>", in: text) { _, _ in "~~" }
        text = replacing("</(?:del|s|strike)\\s*>", in: text) { _, _ in "~~" }
        text = replacing("<br\\b[^>]*>", in: text) { _, _ in " " }
        text = stripTags(text)
        text = decodeEntities(text)
        return collapseWhitespace(text)
    }

    private static func stripTags(_ text: String) -> String {
        replacing("</?[A-Za-z][A-Za-z0-9-]*(?:\\s[^<>]*?)?/?>", in: text) { _, _ in "" }
    }

    private static func attribute(_ name: String, in attributes: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        var value: String?
        _ = replacing(pattern, in: attributes) { match, source in
            for index in 1...3 {
                let candidate = group(match, index, in: source)
                if !candidate.isEmpty {
                    value = candidate
                    break
                }
            }
            return ""
        }
        return value
    }

    private static func resolvedLink(_ href: String, baseURL: URL?) -> String? {
        let trimmed = decodeEntities(href).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("javascript:") || lower.hasPrefix("data:") {
            return nil
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://")
            || lower.hasPrefix("mailto:")
        {
            return sanitizedURL(trimmed)
        }
        guard let baseURL else { return sanitizedURL(trimmed) }
        if trimmed.hasPrefix("#") {
            return sanitizedURL(baseURL.absoluteString + trimmed)
        }
        if trimmed.hasPrefix("/") {
            return sanitizedURL("https://huggingface.co" + trimmed)
        }
        var repoBase = baseURL.absoluteString
        if !repoBase.hasSuffix("/") { repoBase += "/" }
        repoBase += "blob/main/"
        guard let resolved = URL(string: trimmed, relativeTo: URL(string: repoBase)) else {
            return nil
        }
        return sanitizedURL(resolved.absoluteURL.absoluteString)
    }

    private static func sanitizedURL(_ url: String) -> String {
        url.replacingOccurrences(of: " ", with: "%20")
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
    }

    // MARK: - Code spans and pipes

    private static func protectMarkdownCodeSpans(
        in input: String,
        storage: inout [String],
        open: String,
        close: String
    ) -> String {
        let chars = Array(input)
        var output = ""
        var index = 0
        while index < chars.count {
            guard chars[index] == "`" else {
                output.append(chars[index])
                index += 1
                continue
            }
            var run = 1
            while index + run < chars.count, chars[index + run] == "`" {
                run += 1
            }
            var search = index + run
            var closing: Int?
            while search < chars.count {
                if chars[search] == "`" {
                    var closeRun = 1
                    while search + closeRun < chars.count, chars[search + closeRun] == "`" {
                        closeRun += 1
                    }
                    if closeRun == run {
                        closing = search
                        break
                    }
                    search += closeRun
                } else {
                    search += 1
                }
            }
            if let closing {
                storage.append(String(chars[index..<(closing + run)]))
                output += "\(open)\(storage.count - 1)\(close)"
                index = closing + run
            } else {
                output += String(chars[index..<(index + run)])
                index += run
            }
        }
        return output
    }

    private static func markdownCodeSpan(_ content: String) -> String {
        let fence = String(repeating: "`", count: longestBacktickRun(in: content) + 1)
        let needsPadding = content.hasPrefix("`") || content.hasSuffix("`")
        if needsPadding {
            return "\(fence) \(content) \(fence)"
        }
        return "\(fence)\(content)\(fence)"
    }

    private static func fenceFor(_ content: String) -> String {
        String(repeating: "`", count: max(3, longestBacktickRun(in: content) + 1))
    }

    private static func longestBacktickRun(in text: String) -> Int {
        var longest = 0
        var current = 0
        for character in text {
            if character == "`" {
                current += 1
                if current > longest { longest = current }
            } else {
                current = 0
            }
        }
        return longest
    }

    private static func escapePipes(_ text: String) -> String {
        let chars = Array(text)
        var output = ""
        var codeRun = 0
        var index = 0
        while index < chars.count {
            let character = chars[index]
            if character == "`" {
                var run = 1
                while index + run < chars.count, chars[index + run] == "`" { run += 1 }
                if codeRun == 0 {
                    codeRun = run
                } else if codeRun == run {
                    codeRun = 0
                }
                output += String(repeating: "`", count: run)
                index += run
                continue
            }
            if character == "\\", index + 1 < chars.count {
                output.append(character)
                output.append(chars[index + 1])
                index += 2
                continue
            }
            if character == "|", codeRun == 0 {
                output += "\\|"
            } else {
                output.append(character)
            }
            index += 1
        }
        return output
    }

    private static func restorePlaceholders(
        in input: String,
        storage: [String],
        open: String,
        close: String
    ) -> String {
        guard !storage.isEmpty else { return input }
        var text = input
        for (index, value) in storage.enumerated() {
            text = text.replacingOccurrences(of: "\(open)\(index)\(close)", with: value)
        }
        return text
    }

    // MARK: - Entities and whitespace

    private static func decodeEntities(_ text: String) -> String {
        replacing("&(#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]+);", in: text) {
            match, source in
            let body = group(match, 1, in: source)
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                let hex = String(body.dropFirst(2))
                if let value = UInt32(hex, radix: 16), let scalar = UnicodeScalar(value) {
                    return String(scalar)
                }
                return "&\(body);"
            }
            if body.hasPrefix("#") {
                let decimal = String(body.dropFirst())
                if let value = UInt32(decimal), let scalar = UnicodeScalar(value) {
                    return String(scalar)
                }
                return "&\(body);"
            }
            let key = body.lowercased()
            if let value = entities[key] {
                return value
            }
            return "&\(body);"
        }
    }

    private static let entities: [String: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": " ",
        "mdash": "—",
        "ndash": "–",
        "hellip": "…",
        "rarr": "→",
        "larr": "←",
        "times": "×",
        "middot": "·",
        "bull": "•",
        "copy": "©",
        "reg": "®",
        "trade": "™",
        "laquo": "«",
        "raquo": "»",
        "lsquo": "‘",
        "rsquo": "’",
        "ldquo": "“",
        "rdquo": "”",
        "deg": "°",
        "plusmn": "±",
        "le": "≤",
        "ge": "≥",
        "ne": "≠",
        "asymp": "≈",
        "infin": "∞",
        "check": "✓",
        "cross": "✗",
        "zwnj": "",
        "zwj": "",
        "zerowidthspace": "",
    ]

    private static func collapseWhitespace(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Cleanup

    private static func tidy(_ input: String) -> String {
        var output: [String] = []
        var fence: (marker: Character, count: Int)?

        for rawLine in input.components(separatedBy: "\n") {
            if let open = fence {
                output.append(
                    rawLine.replacingOccurrences(
                        of: "[ \\t]+$", with: "", options: .regularExpression
                    )
                )
                if isClosingFence(rawLine, marker: open.marker, count: open.count) {
                    fence = nil
                }
                continue
            }
            if let open = openingFence(rawLine) {
                if let last = output.last, !last.isEmpty {
                    output.append("")
                }
                output.append(rawLine)
                fence = open
                continue
            }
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if let last = output.last, !last.isEmpty {
                    output.append("")
                }
            } else {
                output.append(line)
            }
        }

        while let last = output.last, last.isEmpty {
            output.removeLast()
        }
        return output.joined(separator: "\n")
    }

    private static func truncate(_ text: String, limit: Int) -> (String, Bool) {
        guard text.count > limit else { return (text, false) }
        let prefix = String(text.prefix(limit))
        var cut = prefix
        if let range = prefix.range(of: "\n\n", options: .backwards),
            prefix.distance(from: prefix.startIndex, to: range.lowerBound) >= limit * 6 / 10
        {
            cut = String(prefix[..<range.lowerBound])
        } else if let index = prefix.lastIndex(of: "\n"),
            prefix.distance(from: prefix.startIndex, to: index) >= limit * 8 / 10
        {
            cut = String(prefix[..<index])
        } else if let space = prefix.lastIndex(of: " "),
            prefix.distance(from: prefix.startIndex, to: space) >= limit * 9 / 10
        {
            cut = String(prefix[..<space])
        }

        let fences = cut.components(separatedBy: "\n").filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
        }
        if fences.count % 2 == 1, let last = fences.last {
            let trimmed = last.trimmingCharacters(in: .whitespaces)
            let marker = trimmed.prefix(while: { $0 == "`" || $0 == "~" })
            cut += "\n" + String(marker.prefix(3))
        }
        return (cut.trimmingCharacters(in: .newlines) + "\n\n…", true)
    }

    // MARK: - Preview

    private static func previewText(from markdown: String) -> String {
        let lines = markdown.components(separatedBy: "\n")
        var snippet = ""
        if let headingIndex = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("#")
        }) {
            snippet = previewSnippet(from: Array(lines[(headingIndex + 1)...]))
        }
        if snippet.isEmpty {
            snippet = previewSnippet(from: lines)
        }
        if snippet.isEmpty {
            snippet = String(markdown.prefix(600))
        }

        var text = plainInline(snippet)
        text =
            text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard text.count > 220 else { return text }
        let prefix = String(text.prefix(220))
        if let space = prefix.lastIndex(of: " ") {
            return String(prefix[..<space]) + "…"
        }
        return prefix + "…"
    }

    private static func previewSnippet(from lines: [String]) -> String {
        var paragraph: [String] = []
        var inFence = false

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                inFence.toggle()
                if !paragraph.isEmpty { break }
                continue
            }
            if inFence { continue }
            if line.isEmpty {
                if !paragraph.isEmpty { break }
                continue
            }
            if line.hasPrefix("#") || line.hasPrefix("|") || line.hasPrefix("---")
                || line.hasPrefix("![")
            {
                if !paragraph.isEmpty { break }
                continue
            }
            if line == ">" {
                if !paragraph.isEmpty { break }
                continue
            }
            if isStandaloneLinkLine(line) {
                if !paragraph.isEmpty { break }
                continue
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("> ") {
                paragraph.append(String(line.dropFirst(2)))
            } else {
                paragraph.append(line)
            }
            if paragraph.joined(separator: " ").count >= 260 { break }
        }
        return paragraph.joined(separator: " ")
    }

    private static func isStandaloneLinkLine(_ line: String) -> Bool {
        guard line.hasPrefix("["), line.hasSuffix(")") else { return false }
        guard let close = line.firstIndex(of: "]") else { return false }
        let afterClose = line.index(after: close)
        return afterClose < line.endIndex && line[afterClose] == "("
    }

    private static func plainInline(_ input: String) -> String {
        var text = input
        text = replacing("\\[!\\[[^\\]]*\\]\\([^)]*\\)\\]\\([^)]*\\)", in: text) { _, _ in "" }
        text = replacing("!\\[[^\\]]*\\]\\([^)]*\\)", in: text) { _, _ in "" }
        text = replacing("\\[([^\\]]*)\\]\\([^)]*\\)", in: text) { match, source in
            group(match, 1, in: source)
        }
        text = replacing("\\[![A-Za-z]+\\]", in: text) { _, _ in "" }
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "__", with: "")
        text = text.replacingOccurrences(of: "~~", with: "")
        text = text.replacingOccurrences(of: "*", with: "")
        text = text.replacingOccurrences(of: "`", with: "")
        text = stripTags(text)
        return decodeEntities(text)
    }

    // MARK: - Regex helpers

    private static func replacing(
        _ pattern: String,
        in input: String,
        options: NSRegularExpression.Options = [.caseInsensitive],
        _ transform: (NSTextCheckingResult, String) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return input
        }
        let fullRange = NSRange(input.startIndex..., in: input)
        let matches = regex.matches(in: input, options: [], range: fullRange)
        guard !matches.isEmpty else { return input }

        var output = ""
        output.reserveCapacity(input.utf8.count + 64)
        var cursor = input.startIndex
        for match in matches {
            guard let range = Range(match.range, in: input) else { continue }
            output += input[cursor..<range.lowerBound]
            output += transform(match, input)
            cursor = range.upperBound
        }
        output += input[cursor...]
        return output
    }

    private static func group(
        _ match: NSTextCheckingResult, _ index: Int, in source: String
    ) -> String {
        guard index < match.numberOfRanges,
            let range = Range(match.range(at: index), in: source)
        else { return "" }
        return String(source[range])
    }
}

/// Fetches model card READMEs from Hugging Face with a local disk cache.
actor HFReadmeStore {
    static let shared = HFReadmeStore()

    private static let maxBytes = 2_000_000
    private static let failureRetryInterval: TimeInterval = 60

    private var memoryCache: [String: HFReadmeDocument] = [:]
    private var missingKeys: Set<String> = []
    private var lastFailure: [String: Date] = [:]
    private var inFlight: [String: Task<HFReadmeResult, Never>] = [:]

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    private lazy var cacheDirectory: URL? = {
        guard
            let base = FileManager.default.urls(
                for: .cachesDirectory,
                in: .userDomainMask
            ).first
        else { return nil }
        let dir = base.appendingPathComponent("LamoMLX/HFReadmes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    func document(for repositoryURL: URL, refresh: Bool = false) async -> HFReadmeResult {
        let key = cacheKey(for: repositoryURL)
        guard !key.isEmpty else { return .failed }

        if !refresh {
            if let cached = memoryCache[key] {
                return .available(cached)
            }
            if missingKeys.contains(key) {
                return .missing
            }
            if let disk = loadFromDisk(key: key, repositoryURL: repositoryURL) {
                memoryCache[key] = disk
                return .available(disk)
            }
            if let failedAt = lastFailure[key],
                Date().timeIntervalSince(failedAt) < Self.failureRetryInterval
            {
                return .failed
            }
        }

        if let existing = inFlight[key] {
            return await existing.value
        }

        let task = Task<HFReadmeResult, Never> {
            await self.fetchDocument(for: repositoryURL, key: key)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    // MARK: - Network

    private func fetchDocument(
        for repositoryURL: URL, key: String
    ) async -> HFReadmeResult {
        guard let url = readmeURL(for: repositoryURL) else {
            lastFailure[key] = Date()
            return .failed
        }

        var request = URLRequest(url: url)
        request.setValue("text/plain, text/markdown;q=0.9, */*;q=0.5", forHTTPHeaderField: "Accept")
        request.setValue("LamoMLX", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                lastFailure[key] = Date()
                return .failed
            }
            if http.statusCode == 404 {
                missingKeys.insert(key)
                lastFailure[key] = nil
                return .missing
            }
            guard http.statusCode == 200, !data.isEmpty, data.count <= Self.maxBytes,
                let raw = String(data: data, encoding: .utf8)
            else {
                lastFailure[key] = Date()
                return .failed
            }

            let document = HFReadmeFormatter.format(raw, baseURL: repositoryURL)
            guard !document.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                missingKeys.insert(key)
                lastFailure[key] = nil
                return .missing
            }

            missingKeys.remove(key)
            lastFailure[key] = nil
            memoryCache[key] = document
            if let diskURL = diskURL(for: key) {
                try? data.write(to: diskURL, options: .atomic)
            }
            return .available(document)
        } catch {
            if Task.isCancelled { return .failed }
            lastFailure[key] = Date()
            return .failed
        }
    }

    private func readmeURL(for repositoryURL: URL) -> URL? {
        guard var components = URLComponents(url: repositoryURL, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == "https",
            components.host?.lowercased() == "huggingface.co"
        else { return nil }
        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !path.isEmpty else { return nil }
        components.path = "/" + path + "/raw/main/README.md"
        components.query = nil
        components.fragment = nil
        return components.url
    }

    // MARK: - Disk cache

    private func cacheKey(for repositoryURL: URL) -> String {
        repositoryURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
    }

    private func diskURL(for key: String) -> URL? {
        guard let dir = cacheDirectory, !key.isEmpty else { return nil }
        let safe = String(
            key.map { character -> Character in
                if character.isLetter || character.isNumber || character == "-"
                    || character == "_" || character == "."
                {
                    return character
                }
                return "_"
            })
        return dir.appendingPathComponent(safe + ".md")
    }

    private func loadFromDisk(key: String, repositoryURL: URL) -> HFReadmeDocument? {
        guard let url = diskURL(for: key),
            let data = try? Data(contentsOf: url),
            !data.isEmpty,
            data.count <= Self.maxBytes,
            let raw = String(data: data, encoding: .utf8)
        else { return nil }
        let document = HFReadmeFormatter.format(raw, baseURL: repositoryURL)
        guard !document.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return document
    }
}
