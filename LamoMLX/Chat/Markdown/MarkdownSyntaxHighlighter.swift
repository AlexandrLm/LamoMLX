import SwiftUI

/// Heuristic syntax highlighting for code blocks in model answers.
///
/// This is a small hand-written scanner rather than a bag of regular
/// expressions: strings and comments have to win over keywords, and streamed
/// code is often temporarily unterminated. The scanner never changes text,
/// only its color, and unknown languages fall back to plain text.
enum MarkdownSyntaxHighlighter {
    static func attributed(_ code: String, language: String?) -> AttributedString {
        guard
            !code.isEmpty,
            let definition = SyntaxLanguage.named(language),
            code.utf16.count <= 60_000
        else {
            return AttributedString(code)
        }

        var scanner = SyntaxScanner(code: code, language: definition)
        let tokens = scanner.run()
        guard !tokens.isEmpty else { return AttributedString(code) }

        var result = AttributedString()
        var cursor = code.startIndex

        for token in tokens {
            guard token.range.lowerBound >= cursor else { continue }
            if cursor < token.range.lowerBound {
                result.append(AttributedString(String(code[cursor..<token.range.lowerBound])))
            }

            var piece = AttributedString(String(code[token.range]))
            piece.foregroundColor = token.kind.color
            result.append(piece)
            cursor = token.range.upperBound
        }

        if cursor < code.endIndex {
            result.append(AttributedString(String(code[cursor...])))
        }
        return result
    }
}

@MainActor
enum MarkdownHighlightCache {
    /// Same reasoning as `MarkdownInlineCache`: the source string is shared
    /// with the key rather than copied into an interpolated one. A growing
    /// code block is re-looked-up on every flush.
    private struct Key: Hashable {
        let language: String?
        let code: String
    }

    private static var values: [Key: AttributedString] = [:]
    private static var order: [Key] = []
    private static let limit = 80

    /// Streaming rebuilds the same growing code block many times; completed
    /// blocks are reused instead of rescanned.
    static func attributed(_ code: String, language: String?) -> AttributedString {
        let key = Key(language: language, code: code)
        if let cached = values[key] { return cached }

        let value = MarkdownSyntaxHighlighter.attributed(code, language: language)
        values[key] = value
        order.append(key)

        if order.count > limit {
            for stale in order.prefix(limit / 2) {
                values[stale] = nil
            }
            order.removeFirst(limit / 2)
        }
        return value
    }
}
