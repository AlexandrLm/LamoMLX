import Foundation

/// Source-level fixes applied before Foundation parses inline Markdown.
///
/// Foundation's parser knows CommonMark, but chat models also write inline
/// LaTeX (`\(x^2\)`, `$x^2$`) and a few HTML tags (`<br>`, `<b>`, `<sup>`).
/// Left alone, `\(` turns into a bare parenthesis and the tags show up as
/// text. Code spans are copied verbatim: nothing inside backticks is touched.
enum MarkdownInlineSource {
    static func prepare(_ source: String) -> String {
        guard
            source.contains("$") || source.contains("\\(") || source.contains("<")
        else { return source }

        let characters = Array(source)
        var output = ""
        output.reserveCapacity(source.count)
        var index = 0

        while index < characters.count {
            let character = characters[index]

            switch character {
            case "`":
                let end = codeSpanEnd(characters, from: index)
                output.append(contentsOf: characters[index..<end])
                index = end

            case "\\":
                guard index + 1 < characters.count else {
                    output.append(character)
                    index += 1
                    continue
                }
                if characters[index + 1] == "(",
                    let close = find(["\\", ")"], in: characters, from: index + 2)
                {
                    let latex = String(characters[(index + 2)..<close])
                    output += escapedMath(latex)
                    index = close + 2
                } else {
                    // Keep every other escape intact, including `\$`.
                    output.append(character)
                    output.append(characters[index + 1])
                    index += 2
                }

            case "$":
                if let math = dollarMath(characters, from: index) {
                    output += escapedMath(math.latex)
                    index = math.end
                } else {
                    output.append(character)
                    index += 1
                }

            case "<":
                if let tag = htmlTag(characters, from: index) {
                    output += tag.replacement
                    index = tag.end
                } else {
                    output.append(character)
                    index += 1
                }

            default:
                output.append(character)
                index += 1
            }
        }

        return output
    }

    // MARK: - Streaming

    /// Closes what a still-streaming answer has opened but not finished yet,
    /// so `**полужи` already reads as bold instead of flashing asterisks, and
    /// a half-written link shows its label instead of raw brackets.
    static func closingOpenDelimiters(_ source: String) -> String {
        var text = hidingPartialLink(source)
        let characters = Array(text)

        var codeRun = 0
        var codeOpener = 0
        // Openers outside code, in order: the latest one has to close first.
        var openers: [(token: String, offset: Int)] = []
        var mathOpen = false
        var index = 0

        func toggle(_ token: String, at offset: Int) {
            if let last = openers.lastIndex(where: { $0.token == token }) {
                openers.remove(at: last)
            } else {
                openers.append((token, offset))
            }
        }

        while index < characters.count {
            let character = characters[index]

            if character == "`" {
                let run = characters[index...].prefix { $0 == "`" }.count
                if codeRun == 0 {
                    codeRun = run
                    codeOpener = index
                } else if run == codeRun {
                    codeRun = 0
                }
                index += run
                continue
            }

            if codeRun > 0 {
                index += 1
                continue
            }

            if character == "\\", index + 1 < characters.count {
                switch characters[index + 1] {
                case "(": mathOpen = true
                case ")": mathOpen = false
                default: break
                }
                index += 2
                continue
            }

            if character == "*" || character == "~" {
                let run = characters[index...].prefix { $0 == character }.count
                if character == "*" {
                    if run >= 2 { toggle("**", at: index) }
                    if run == 3 { toggle("*", at: index + 2) }
                } else if run == 2 {
                    toggle("~~", at: index)
                }
                index += run
                continue
            }

            index += 1
        }

        if codeRun > 0 {
            let content = characters[(codeOpener + codeRun)...]
            if content.allSatisfy(\.isWhitespace) {
                return String(characters[..<codeOpener])
                    .trimmingTrailingWhitespace()
            }
            return text + String(repeating: "`", count: codeRun)
        }

        if mathOpen {
            text += "\\)"
        }

        guard !openers.isEmpty else { return text }

        // An opener at the very end has nothing to format yet: drop it.
        var trimmedCharacters = characters
        while let last = openers.last,
            trimmedCharacters[(last.offset + last.token.count)...]
                .allSatisfy(\.isWhitespace)
        {
            trimmedCharacters.removeSubrange(last.offset...)
            openers.removeLast()
        }

        var repaired = String(trimmedCharacters).trimmingTrailingWhitespace()
        if mathOpen {
            repaired += "\\)"
        }
        for opener in openers.reversed() {
            repaired += opener.token
        }
        return repaired
    }

    /// `[label](https://exa` at the end of a streamed answer becomes `label`.
    private static func hidingPartialLink(_ text: String) -> String {
        guard let open = text.range(of: "](", options: .backwards),
            !text[open.upperBound...].contains(")"),
            !text[open.upperBound...].contains(where: \.isWhitespace),
            let labelStart = text[..<open.lowerBound].lastIndex(of: "[")
        else { return text }

        let label = text[text.index(after: labelStart)..<open.lowerBound]
        guard !label.contains("]") else { return text }
        return String(text[..<labelStart]) + label
    }

    // MARK: - Pieces

    /// Index just past a code span that starts at `start`, or past the
    /// backtick run when the span never closes.
    private static func codeSpanEnd(_ characters: [Character], from start: Int) -> Int {
        let run = characters[start...].prefix { $0 == "`" }.count
        var index = start + run
        while index < characters.count {
            if characters[index] == "`" {
                let closing = characters[index...].prefix { $0 == "`" }.count
                if closing == run {
                    return index + closing
                }
                index += closing
            } else {
                index += 1
            }
        }
        return start + run
    }

    private static func find(
        _ pattern: [Character],
        in characters: [Character],
        from start: Int
    ) -> Int? {
        guard pattern.count <= characters.count else { return nil }
        var index = start
        while index + pattern.count <= characters.count {
            if characters[index] == "\n" { return nil }
            if Array(characters[index..<(index + pattern.count)]) == pattern {
                return index
            }
            index += 1
        }
        return nil
    }

    /// `$…$` or `$$…$$` on one line, following Pandoc's rules so that sums of
    /// money stay text: the opening `$` is followed by a non-space, the
    /// closing one follows a non-space and is not followed by a digit.
    private static func dollarMath(
        _ characters: [Character],
        from start: Int
    ) -> (latex: String, end: Int)? {
        let isDouble = start + 1 < characters.count && characters[start + 1] == "$"
        let width = isDouble ? 2 : 1
        let contentStart = start + width
        guard contentStart < characters.count,
            !characters[contentStart].isWhitespace,
            characters[contentStart] != "$"
        else { return nil }

        var index = contentStart
        while index < characters.count {
            let character = characters[index]
            if character == "\n" { return nil }
            if character == "\\" {
                index += 2
                continue
            }
            if character == "$" {
                if isDouble {
                    guard index + 1 < characters.count, characters[index + 1] == "$" else {
                        return nil
                    }
                } else {
                    let after = index + 1
                    if characters[index - 1].isWhitespace
                        || (after < characters.count && characters[after].isNumber)
                    {
                        index += 1
                        continue
                    }
                }
                guard index > contentStart else { return nil }
                return (String(characters[contentStart..<index]), index + width)
            }
            index += 1
        }
        return nil
    }

    /// Rendered math is plain text to Markdown: every ASCII punctuation mark is
    /// escaped so `*` or `_` from a formula never starts emphasis.
    private static func escapedMath(_ latex: String) -> String {
        let rendered = MarkdownMath.render(latex)
            .replacingOccurrences(of: "\n", with: " ")
        var output = ""
        for character in rendered {
            if character.isASCII, character.isPunctuation || character.isSymbol {
                output.append("\\")
            }
            output.append(character)
        }
        return output
    }

    // MARK: - HTML

    private static let simpleTags: [String: String] = [
        "br": "\n", "br/": "\n", "br /": "\n",
        "b": "**", "/b": "**", "strong": "**", "/strong": "**",
        "i": "*", "/i": "*", "em": "*", "/em": "*",
        "s": "~~", "/s": "~~", "del": "~~", "/del": "~~", "strike": "~~", "/strike": "~~",
        "u": "", "/u": "", "mark": "", "/mark": "", "span": "", "/span": "",
        "p": "", "/p": "",
    ]

    private static func htmlTag(
        _ characters: [Character],
        from start: Int
    ) -> (replacement: String, end: Int)? {
        // `a < b` is a comparison, not a tag.
        guard start + 1 < characters.count,
            characters[start + 1].isLetter || characters[start + 1] == "/",
            let close = characters[start...].prefix(16).firstIndex(of: ">")
        else { return nil }
        let name = String(characters[(start + 1)..<close])
            .lowercased()
            .trimmingCharacters(in: .whitespaces)
        let end = close + 1

        if let replacement = simpleTags[name] {
            return (replacement, end)
        }

        // Tags whose content needs its own treatment.
        guard name == "sup" || name == "sub" || name == "code" else { return nil }
        let closing = Array("</\(name)>")
        guard let closeTag = findIgnoringCase(closing, in: characters, from: end) else {
            return nil
        }
        let content = String(characters[end..<closeTag])
        let after = closeTag + closing.count

        switch name {
        case "sup": return (MarkdownMath.superscript(content), after)
        case "sub": return (MarkdownMath.subscript(content), after)
        default:
            guard !content.contains("`") else { return nil }
            return ("`\(content)`", after)
        }
    }

    private static func findIgnoringCase(
        _ pattern: [Character],
        in characters: [Character],
        from start: Int
    ) -> Int? {
        let lowered = pattern.map { Character($0.lowercased()) }
        var index = start
        while index + lowered.count <= characters.count {
            if characters[index..<(index + lowered.count)]
                .map({ Character($0.lowercased()) }) == lowered
            {
                return index
            }
            index += 1
        }
        return nil
    }
}

private extension String {
    func trimmingTrailingWhitespace() -> String {
        var copy = self
        while copy.last?.isWhitespace == true {
            copy.removeLast()
        }
        return copy
    }
}
