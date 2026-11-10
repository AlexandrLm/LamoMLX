import Foundation

/// Walks the code once and emits colored token ranges. Per-language scanners
/// live in `MarkdownSyntaxScanner+Scripts` and `+Markup`.

// MARK: - Scanner

struct SyntaxScanner {
    let code: String
    let language: SyntaxLanguage

    var index: String.Index
    var tokens: [SyntaxToken] = []
    var braceDepth = 0
    var atLineStart = true

    init(code: String, language: SyntaxLanguage) {
        self.code = code
        self.language = language
        self.index = code.startIndex
    }

    mutating func run() -> [SyntaxToken] {
        while index < code.endIndex {
            if scanComment() { continue }

            if language.family == .yaml,
                atLineStart,
                let character = current,
                isYAMLKeyStart(character),
                scanYAMLKey()
            {
                continue
            }

            if scanStringLiteral() { continue }

            guard let character = current else { break }

            if character.isNumber {
                scanNumber()
                continue
            }

            switch language.family {
            case .markup:
                if character == "<" {
                    scanMarkupTag()
                    continue
                }

            case .bash:
                if character == "$" {
                    scanShellVariable()
                    continue
                }

            case .yaml:
                break

            case .css:
                if character == "#" {
                    scanCSSColorOrSelector()
                    continue
                }
                if character == ".", let next = peek(1), isIdentifierStart(next) {
                    scanCSSSelector()
                    continue
                }
                if character == "{" {
                    braceDepth += 1
                    advance()
                    continue
                }
                if character == "}" {
                    braceDepth = max(0, braceDepth - 1)
                    advance()
                    continue
                }
                if character == "@", scanAnnotation() { continue }

            case .cLike, .javascript:
                if (character == "@" || character == "#"), scanAnnotation() { continue }

            case .python:
                if character == "@", scanAnnotation() { continue }

            case .json, .sql:
                break
            }

            if isIdentifierStart(character) {
                scanIdentifier()
                continue
            }

            advance()
        }

        return tokens
    }

    // MARK: Navigation

    var current: Character? {
        index < code.endIndex ? code[index] : nil
    }

    var previousCharacter: Character? {
        guard index > code.startIndex else { return nil }
        return code[code.index(before: index)]
    }

    func peek(_ offset: Int) -> Character? {
        guard
            let position = code.index(index, offsetBy: offset, limitedBy: code.endIndex),
            position < code.endIndex
        else {
            return nil
        }
        return code[position]
    }

    func starts(with prefix: String) -> Bool {
        code[index...].hasPrefix(prefix)
    }

    mutating func advance(_ count: Int = 1) {
        var steps = 0
        while steps < count, index < code.endIndex {
            let character = code[index]
            index = code.index(after: index)
            steps += 1

            if character == "\n" {
                atLineStart = true
            } else if character != " " && character != "\t" {
                atLineStart = false
            }
        }
    }

    mutating func add(_ range: Range<String.Index>, _ kind: SyntaxKind) {
        guard range.lowerBound < range.upperBound else { return }

        if let last = tokens.last, last.kind == kind, last.range.upperBound == range.lowerBound {
            tokens[tokens.count - 1].range = last.range.lowerBound..<range.upperBound
        } else {
            tokens.append(SyntaxToken(range: range, kind: kind))
        }
    }
}
