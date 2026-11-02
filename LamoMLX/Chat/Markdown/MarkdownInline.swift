import SwiftUI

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
                attributed[run.range].backgroundColor = Color.primary.opacity(0.075)
            }

            if run.isLink {
                attributed[run.range].foregroundColor = .accentColor
                attributed[run.range].underlineStyle = .single
            }
        }

        return attributed
    }
}
