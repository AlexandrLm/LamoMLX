import SwiftUI

/// One block of Markdown parsed from a model answer.
struct MarkdownBlock: Identifiable {
    struct Item: Identifiable {
        let id: Int
        var text: String
        let depth: Int
        let number: Int?
    }

    enum Kind {
        case paragraph(String)
        case heading(level: Int, text: String)
        case bulletList([Item])
        case numberedList([Item])
        case quote(String)
        case code(language: String?, code: String)
        case rule
    }

    let id: Int
    let kind: Kind
}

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
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var index = 0

        func add(_ kind: MarkdownBlock.Kind) {
            blocks.append(MarkdownBlock(id: blocks.count, kind: kind))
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
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()

                let fence = String(trimmed.prefix(3))
                let info = String(trimmed.dropFirst(3))
                    .trimmingCharacters(in: .whitespaces)
                let language = info
                    .split(whereSeparator: { $0.isWhitespace })
                    .first
                    .map(String.init)

                index += 1
                var code: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(fence) {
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
                    let raw = lines[index]
                    let candidate = raw.trimmingCharacters(in: .whitespaces)
                    guard let parsed = listItem(candidate), parsed.kind == firstItem.kind else {
                        break
                    }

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

    private static func isThematicBreak(_ line: String) -> Bool {
        let compact = line.filter { $0 != " " && $0 != "\t" }
        guard compact.count >= 3, let marker = compact.first else { return false }
        guard marker == "-" || marker == "*" || marker == "_" else { return false }
        return compact.allSatisfy { $0 == marker }
    }
}

enum MarkdownInline {
    static func attributed(_ source: String) -> AttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        options.failurePolicy = .returnPartiallyParsedIfPossible

        if let attributed = try? AttributedString(markdown: source, options: options) {
            return attributed
        }
        return AttributedString(source)
    }
}

/// Renders a model answer with lightweight, chat-friendly formatting.
struct FormattedText: View {
    let text: String
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 11) {
            ForEach(MarkdownParser.parse(text)) { block in
                MarkdownBlockView(block: block, compact: compact)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let compact: Bool

    var body: some View {
        switch block.kind {
        case .paragraph(let text):
            inline(text, font: compact ? .callout : .body)

        case .heading(let level, let text):
            inline(text, font: headingFont(level))
                .padding(.top, 2)

        case .bulletList(let items):
            list(items, ordered: false)

        case .numberedList(let items):
            list(items, ordered: true)

        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.accentColor.opacity(0.45))
                    .frame(width: 3)
                inline(text, font: .callout)
                    .foregroundStyle(.secondary)
            }

        case .code(let language, let code):
            codeBlock(language: language, code: code)

        case .rule:
            Divider()
        }
    }

    private func inline(_ text: String, font: Font) -> some View {
        Text(MarkdownInline.attributed(text))
            .font(font)
            .lineSpacing(compact ? 2 : 4)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title3.bold()
        case 2: .headline
        default: .subheadline.bold()
        }
    }

    private func list(_ items: [MarkdownBlock.Item], ordered: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(ordered ? "\((item.number ?? (index + 1)))." : "•")
                        .font(.callout.weight(ordered ? .semibold : .regular))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(minWidth: ordered ? 20 : 10, alignment: .trailing)

                    inline(item.text, font: compact ? .callout : .body)
                }
                .padding(.leading, CGFloat(item.depth) * 16)
            }
        }
    }

    private func codeBlock(language: String?, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "curlybraces")
                    .font(.system(size: 10, weight: .semibold))
                Text(language?.uppercased() ?? "CODE")
                    .font(.caption2.weight(.semibold))
                    .tracking(0.6)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.04))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code.isEmpty ? " " : code)
                    .font(.system(size: 13, design: .monospaced))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(12)
            }
        }
        .background(Color.primary.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07))
        )
    }
}
