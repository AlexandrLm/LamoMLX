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
    /// streamed answers easier to scan: tinted inline code and links that look
    /// like links instead of ordinary text.
    static func attributed(_ source: String, codeSize: CGFloat? = nil) -> AttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        options.failurePolicy = .returnPartiallyParsedIfPossible

        guard
            var attributed = try? AttributedString(markdown: source, options: options)
        else {
            return AttributedString(source)
        }

        let runs = attributed.runs.map { run in
            (
                range: run.range,
                isCode: run.inlinePresentationIntent?.contains(.code) == true,
                isLink: run.link != nil
            )
        }

        for run in runs {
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
}
