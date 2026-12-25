import Foundation

extension SyntaxScanner {
    // MARK: Markup

    mutating func scanMarkupTag() {
        advance() // <

        if current == "/" {
            advance()
        }

        // <!DOCTYPE ...> and <?xml ... ?> are declarations, not elements.
        if current == "!" || current == "?" {
            let start = index
            while index < code.endIndex, code[index] != ">" {
                advance()
            }
            if current == ">" { advance() }
            add(start..<index, .keyword)
            return
        }

        guard let first = current, first.isLetter else { return }

        let nameStart = index
        while let character = current, isIdentifierPart(character) || character == "-"
            || character == ":" || character == "."
        {
            advance()
        }
        add(nameStart..<index, .keyword)

        while index < code.endIndex {
            guard let character = current else { return }

            if character == ">" {
                advance()
                return
            }

            if character == "\"" || character == "'" {
                if let range = scanStringContent(
                    delimiter: String(character),
                    allowsNewlines: true
                ) {
                    add(range, .string)
                }
                continue
            }

            if isIdentifierStart(character) {
                let attributeStart = index
                while let inner = current, isIdentifierPart(inner) || inner == "-"
                    || inner == ":"
                {
                    advance()
                }
                add(attributeStart..<index, .property)
                continue
            }

            advance()
        }
    }

    // MARK: CSS

    mutating func scanCSSColorOrSelector() {
        let start = index
        var probe = code.index(after: index)
        var hexDigits = 0

        while probe < code.endIndex, code[probe].isHexDigit {
            hexDigits += 1
            probe = code.index(after: probe)
        }

        let isBoundary = probe == code.endIndex || !isIdentifierPart(code[probe])
        if [3, 4, 6, 8].contains(hexDigits), isBoundary {
            while index < probe { advance() }
            add(start..<index, .string)
            return
        }

        advance() // #
        while let character = current, isIdentifierPart(character) || character == "-" {
            advance()
        }
        add(start..<index, .type)
    }

    mutating func scanCSSSelector() {
        let start = index
        advance() // .
        while let character = current, isIdentifierPart(character) || character == "-" {
            advance()
        }
        add(start..<index, .type)
    }

    // MARK: YAML

    var isValueBoundary: Bool {
        guard let previous = previousCharacter else { return true }
        return previous.isWhitespace || previous == ":" || previous == "-"
            || previous == "[" || previous == "{" || previous == ","
    }

    func isYAMLKeyStart(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "-"
            || character == "\"" || character == "'"
    }

    mutating func scanYAMLKey() -> Bool {
        let start = index
        var probe = index

        while probe < code.endIndex, code[probe] != "\n", code[probe] != ":" {
            probe = code.index(after: probe)
        }

        guard probe < code.endIndex, code[probe] == ":" else { return false }

        let after = code.index(after: probe)
        if after < code.endIndex,
            code[after] != " ", code[after] != "\t", code[after] != "\n"
        {
            return false
        }

        let key = String(code[start..<probe]).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return false }

        while index < probe { advance() }
        add(start..<index, .property)
        return true
    }

    // MARK: Character classes

    func isIdentifierStart(_ character: Character) -> Bool {
        character.isLetter || character == "_" || character == "$"
    }

    func isIdentifierPart(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "$"
    }
}
