import SwiftUI

@MainActor
enum MarkdownInlineCache {
    private static var values: [String: AttributedString] = [:]
    private static var order: [String] = []

    /// Inline parsing is pure for a given text and code size; during streaming
    /// the same completed blocks are rebuilt many times.
    static func attributed(_ source: String, codeSize: CGFloat?) -> AttributedString {
        let key = "\(codeSize ?? -1)|\(source)"
        if let cached = values[key] { return cached }

        let value = MarkdownInline.attributed(source, codeSize: codeSize)
        values[key] = value
        order.append(key)
        if order.count > 400 {
            for oldKey in order.prefix(200) {
                values[oldKey] = nil
            }
            order.removeFirst(200)
        }
        return value
    }
}

enum MarkdownInline {
    /// Parses inline Markdown and adds the small visual details that make
    /// streamed answers easier to scan: tinted inline code, links that look
    /// like links instead of ordinary text, and strikethrough.
    static func attributed(_ source: String, codeSize: CGFloat? = nil) -> AttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        options.failurePolicy = .returnPartiallyParsedIfPossible

        guard
            var attributed = try? AttributedString(markdown: source, options: options)
        else {
            return AttributedString(source)
        }

        // Newer Foundation versions understand `~~` and leave the delimiters
        // out. Older ones keep them as literal text; remove them here so the
        // answer looks the same either way.
        applyStrikethrough(to: &attributed)

        let runs = attributed.runs.map { run in
            (
                range: run.range,
                isCode: run.inlinePresentationIntent?.contains(.code) == true,
                isStruck: run.inlinePresentationIntent?.contains(.strikethrough) == true,
                isLink: run.link != nil
            )
        }

        for run in runs {
            // The platform parser removes `~~` and leaves only the intent;
            // Text needs the concrete style to draw the line.
            if run.isStruck {
                attributed[run.range].strikethroughStyle = .single
            }

            if run.isCode {
                if let codeSize {
                    attributed[run.range].font = .system(
                        size: codeSize, design: .monospaced)
                }
                attributed[run.range].backgroundColor = LAMColor.codeSurface
            }

            if run.isLink {
                attributed[run.range].foregroundColor = LAMColor.link
                attributed[run.range].underlineStyle = .single
            }
        }

        return attributed
    }

    private static func applyStrikethrough(to attributed: inout AttributedString) {
        var characters: [Character] = []
        var codeFlags: [Bool] = []

        for run in attributed.runs {
            let isCode = run.inlinePresentationIntent?.contains(.code) == true
            for character in attributed.characters[run.range] {
                characters.append(character)
                codeFlags.append(isCode)
            }
        }

        guard characters.contains("~") else { return }

        var pairs: [(open: Int, close: Int)] = []
        var opening: Int?
        var offset = 0

        while offset + 1 < characters.count {
            let isDelimiter =
                characters[offset] == "~"
                && characters[offset + 1] == "~"
                && !codeFlags[offset]
                && !codeFlags[offset + 1]
                && !(offset > 0 && characters[offset - 1] == "\\")

            guard isDelimiter else {
                offset += 1
                continue
            }

            if let start = opening {
                pairs.append((start, offset))
                opening = nil
            } else {
                opening = offset
            }
            offset += 2
        }

        guard !pairs.isEmpty else { return }

        // Editing from the end keeps the offsets of earlier pairs valid.
        for pair in pairs.reversed() {
            guard
                let closeStart = attributed.index(offset: pair.close),
                let closeEnd = attributed.index(offset: pair.close + 2)
            else { continue }
            attributed.removeSubrange(closeStart..<closeEnd)

            guard
                let openStart = attributed.index(offset: pair.open),
                let openEnd = attributed.index(offset: pair.open + 2)
            else { continue }
            attributed.removeSubrange(openStart..<openEnd)

            guard
                let contentStart = attributed.index(offset: pair.open),
                let contentEnd = attributed.index(offset: pair.close - 2),
                contentStart <= contentEnd
            else { continue }
            attributed[contentStart..<contentEnd].strikethroughStyle = .single
        }
    }
}

private extension AttributedString {
    func index(offset: Int) -> AttributedString.Index? {
        guard offset >= 0 else { return nil }
        let characters = self.characters
        return characters.index(
            characters.startIndex,
            offsetBy: offset,
            limitedBy: characters.endIndex
        )
    }
}
