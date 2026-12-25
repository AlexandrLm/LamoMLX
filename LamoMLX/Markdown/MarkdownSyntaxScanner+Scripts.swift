import Foundation

extension SyntaxScanner {
    // MARK: Comments

    mutating func scanComment() -> Bool {
        switch language.family {
        case .cLike, .javascript, .json, .css:
            if starts(with: "//") {
                scanToEndOfLine()
                return true
            }
            if starts(with: "/*") {
                scanDelimited(open: "/*", close: "*/", kind: .comment)
                return true
            }

        case .python:
            if current == "#" {
                scanToEndOfLine()
                return true
            }

        case .bash, .yaml:
            if current == "#", index == code.startIndex || previousCharacter?.isWhitespace == true {
                scanToEndOfLine()
                return true
            }

        case .sql:
            if starts(with: "--") {
                scanToEndOfLine()
                return true
            }
            if starts(with: "/*") {
                scanDelimited(open: "/*", close: "*/", kind: .comment)
                return true
            }

        case .markup:
            if starts(with: "<!--") {
                scanDelimited(open: "<!--", close: "-->", kind: .comment)
                return true
            }
        }
        return false
    }

    mutating func scanToEndOfLine() {
        let start = index
        while index < code.endIndex, code[index] != "\n" {
            advance()
        }
        add(start..<index, .comment)
    }

    mutating func scanDelimited(open: String, close: String, kind: SyntaxKind) {
        guard starts(with: open) else { return }

        let start = index
        advance(open.count)

        while index < code.endIndex {
            if starts(with: close) {
                advance(close.count)
                break
            }
            advance()
        }

        add(start..<index, kind)
    }

    // MARK: Strings

    mutating func scanStringLiteral() -> Bool {
        switch language.family {
        case .cLike:
            if starts(with: "\"\"\"") {
                return consumeString(delimiter: "\"\"\"", allowsNewlines: true)
            }
            if let marker = regularQuote() {
                return consumeString(delimiter: marker, allowsNewlines: false)
            }

        case .javascript:
            if starts(with: "\"\"\"") {
                return consumeString(delimiter: "\"\"\"", allowsNewlines: true)
            }
            if let marker = regularQuote() {
                return consumeString(delimiter: marker, allowsNewlines: false)
            }
            if current == "`" {
                return consumeString(delimiter: "`", allowsNewlines: true)
            }

        case .python:
            if starts(with: "\"\"\"") || starts(with: "'''") {
                return consumeString(
                    delimiter: String(code[index...].prefix(3)),
                    allowsNewlines: true
                )
            }
            if let marker = regularQuote() {
                return consumeString(delimiter: marker, allowsNewlines: false)
            }

        case .bash:
            if let marker = regularQuote() {
                return consumeString(delimiter: marker, allowsNewlines: true)
            }
            if current == "`" {
                return consumeString(delimiter: "`", allowsNewlines: true)
            }

        case .json:
            if current == "\"" {
                guard
                    let range = scanStringContent(delimiter: "\"", allowsNewlines: false)
                else { return false }

                var probe = index
                while probe < code.endIndex, code[probe] == " " || code[probe] == "\t" {
                    probe = code.index(after: probe)
                }
                let isKey = probe < code.endIndex && code[probe] == ":"
                add(range, isKey ? .property : .string)
                return true
            }

        case .sql:
            if current == "'" {
                return consumeString(delimiter: "'", allowsNewlines: true)
            }
            if current == "\"" {
                return consumeString(delimiter: "\"", allowsNewlines: false)
            }

        case .yaml:
            if let marker = regularQuote(), isValueBoundary {
                return consumeString(delimiter: marker, allowsNewlines: false)
            }

        case .css:
            if let marker = regularQuote() {
                return consumeString(delimiter: marker, allowsNewlines: false)
            }

        case .markup:
            return false
        }

        return false
    }

    func regularQuote() -> String? {
        guard let character = current, character == "\"" || character == "'" else {
            return nil
        }
        return String(character)
    }

    mutating func consumeString(delimiter: String, allowsNewlines: Bool) -> Bool {
        guard
            let range = scanStringContent(
                delimiter: delimiter,
                allowsNewlines: allowsNewlines
            )
        else {
            return false
        }
        add(range, .string)
        return true
    }

    mutating func scanStringContent(
        delimiter: String,
        allowsNewlines: Bool
    ) -> Range<String.Index>? {
        guard starts(with: delimiter) else { return nil }

        let start = index
        advance(delimiter.count)

        while index < code.endIndex {
            if starts(with: delimiter) {
                advance(delimiter.count)
                return start..<index
            }

            if current == "\\" {
                advance()
                if index < code.endIndex { advance() }
                continue
            }

            // An unterminated plain string ends at the line break instead of
            // swallowing the rest of the answer.
            if !allowsNewlines, current == "\n" {
                return start..<index
            }

            advance()
        }

        return start..<index
    }

    // MARK: Numbers

    mutating func scanNumber() {
        let start = index

        if current == "0", let marker = peek(1), "xXbBoO".contains(marker) {
            advance(2)
            while let character = current, character.isHexDigit || character == "_" {
                advance()
            }
        } else {
            while let character = current, character.isNumber || character == "_" {
                advance()
            }

            if current == ".", let next = peek(1), next.isNumber {
                advance()
                while let character = current, character.isNumber || character == "_" {
                    advance()
                }
            }

            if let exponent = current, exponent == "e" || exponent == "E" {
                let signOffset = (peek(1) == "+" || peek(1) == "-") ? 2 : 1
                if let digit = peek(signOffset), digit.isNumber {
                    advance(signOffset)
                    while let character = current, character.isNumber {
                        advance()
                    }
                }
            }
        }

        if language.family == .css {
            if current == "%" {
                advance()
            } else if let unit = current, unit.isLetter {
                while let character = current, character.isLetter {
                    advance()
                }
            }
        }

        add(start..<index, .number)
    }

    // MARK: Identifiers

    mutating func scanIdentifier() {
        let start = index
        while let character = current, isIdentifierPart(character) {
            advance()
        }

        let word = String(code[start..<index])
        let lowered = word.lowercased()
        let lookup = language.caseInsensitive ? lowered : word

        if !lookup.isEmpty, language.keywords.contains(lookup) {
            add(start..<index, .keyword)
            return
        }

        if language.family == .json, ["true", "false", "null"].contains(lowered) {
            add(start..<index, .keyword)
            return
        }

        if language.family == .yaml,
            ["true", "false", "null", "yes", "no", "on", "off"].contains(lowered)
        {
            add(start..<index, .keyword)
            return
        }

        var probe = index
        while probe < code.endIndex, code[probe] == " " || code[probe] == "\t" {
            probe = code.index(after: probe)
        }
        let followedByParen = probe < code.endIndex && code[probe] == "("

        if language.family == .css, braceDepth > 0,
            probe < code.endIndex, code[probe] == ":"
        {
            add(start..<index, .property)
            return
        }

        if language.highlightsTypes, let first = word.first, first.isUppercase {
            add(start..<index, .type)
            return
        }

        if language.highlightsFunctions, followedByParen {
            add(start..<index, .function)
        }
    }

    mutating func scanShellVariable() {
        let start = index
        advance() // $

        if current == "{" {
            while index < code.endIndex, code[index] != "}" {
                advance()
            }
            if current == "}" { advance() }
            add(start..<index, .property)
            return
        }

        if let first = current, isIdentifierStart(first) || first.isNumber {
            while let character = current, isIdentifierPart(character) {
                advance()
            }
            add(start..<index, .type)
        }
    }

    mutating func scanAnnotation() -> Bool {
        let start = index
        advance() // @ or #

        guard let first = current, isIdentifierStart(first) else {
            return true
        }

        while let character = current, isIdentifierPart(character) || character == "." {
            advance()
        }
        add(start..<index, .property)
        return true
    }
}
