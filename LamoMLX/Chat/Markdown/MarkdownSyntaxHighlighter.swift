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

// MARK: - Tokens

private struct SyntaxToken {
    var range: Range<String.Index>
    let kind: SyntaxKind
}

private enum SyntaxKind {
    case keyword
    case string
    case number
    case comment
    case type
    case function
    case property

    var color: Color {
        switch self {
        case .keyword: return SyntaxPalette.keyword
        case .string: return SyntaxPalette.string
        case .number: return SyntaxPalette.number
        case .comment: return SyntaxPalette.comment
        case .type: return SyntaxPalette.type
        case .function: return SyntaxPalette.function
        case .property: return SyntaxPalette.property
        }
    }
}

/// Quiet in both appearances and distinct from the signal accent, so code
/// still reads as part of the transcript rather than a separate theme.
private enum SyntaxPalette {
    static let keyword = Color(light: 0x9B2393, dark: 0xC792EA)
    static let string = Color(light: 0x0B6B2F, dark: 0xA5E075)
    static let number = Color(light: 0x9A5B00, dark: 0xFFB86B)
    static let comment = Color(light: 0x8A8A8A, dark: 0x767676)
    static let type = Color(light: 0x0B5FA5, dark: 0x7DCFFF)
    static let function = Color(light: 0x005E8A, dark: 0x82D2FF)
    static let property = Color(light: 0x6A3EA1, dark: 0xC3A6FF)
}

// MARK: - Languages

private enum SyntaxFamily {
    case cLike
    case javascript
    case python
    case json
    case bash
    case sql
    case yaml
    case markup
    case css
}

private struct SyntaxLanguage {
    let family: SyntaxFamily
    let keywords: Set<String>
    var caseInsensitive = false
    var highlightsTypes = true
    var highlightsFunctions = true

    static func named(_ raw: String?) -> SyntaxLanguage? {
        guard let raw else { return nil }

        let name = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" })
            .first
            .map(String.init)

        guard let name else { return nil }

        switch name {
        case "swift", "swiftui":
            return SyntaxLanguage(family: .cLike, keywords: KeywordSets.cLike)

        case "javascript", "js", "jsx", "node", "nodejs":
            return SyntaxLanguage(family: .javascript, keywords: KeywordSets.javascript)

        case "typescript", "ts", "tsx":
            return SyntaxLanguage(family: .javascript, keywords: KeywordSets.javascript)

        case "python", "py", "python3":
            return SyntaxLanguage(family: .python, keywords: KeywordSets.python)

        case "json", "jsonc":
            return SyntaxLanguage(
                family: .json, keywords: [],
                highlightsTypes: false, highlightsFunctions: false)

        case "bash", "sh", "zsh", "shell", "console", "terminal", "shell-session":
            return SyntaxLanguage(
                family: .bash, keywords: KeywordSets.bash,
                highlightsTypes: false, highlightsFunctions: false)

        case "sql", "postgres", "postgresql", "mysql", "sqlite":
            return SyntaxLanguage(
                family: .sql, keywords: KeywordSets.sql,
                caseInsensitive: true, highlightsTypes: false)

        case "yaml", "yml":
            return SyntaxLanguage(
                family: .yaml, keywords: [],
                highlightsTypes: false, highlightsFunctions: false)

        case "html", "xml", "svg", "xhtml", "plist", "vue":
            return SyntaxLanguage(
                family: .markup, keywords: [],
                highlightsTypes: false, highlightsFunctions: false)

        case "css", "scss", "sass", "less":
            return SyntaxLanguage(
                family: .css, keywords: [],
                highlightsTypes: false)

        case "c", "h", "cpp", "c++", "cc", "cxx", "objc", "objective-c",
            "java", "kotlin", "kt", "kts", "csharp", "cs", "go", "golang",
            "rust", "rs", "dart", "php", "scala", "groovy":
            return SyntaxLanguage(family: .cLike, keywords: KeywordSets.cLike)

        default:
            return nil
        }
    }
}

private enum KeywordSets {
    static let cLike: Set<String> = words(
        """
        let var func function class struct enum protocol extension import export from \
        if else guard return for in while repeat switch case default break continue \
        defer do catch try throw throws async await actor some any where mutating \
        nonmutating static final override public private internal fileprivate open \
        init deinit self Self nil null none true false typealias associatedtype \
        inout lazy weak unowned subscript operator indirect convenience required \
        dynamic is as super new delete typeof instanceof void this yield interface \
        implements package abstract synchronized volatile transient native sealed \
        record permits fun val object companion data when lateinit suspend inline \
        reified const fn mut pub use mod crate impl trait match loop ref move dyn \
        unsafe extern chan range select fallthrough namespace using virtual friend \
        explicit template typename and or not undefined require module exports
        """
    )

    static let javascript: Set<String> = words(
        """
        let var const function return if else for while do switch case break \
        continue new delete typeof instanceof in of class extends super import \
        export default async await try catch finally throw yield static get set \
        this null undefined true false interface type enum implements namespace \
        declare readonly satisfies keyof infer never unknown any string number \
        boolean void as from require module exports
        """
    )

    static let python: Set<String> = words(
        """
        False None True and as assert async await break class continue def del \
        elif else except finally for from global if import in is lambda nonlocal \
        not or pass raise return try while with yield match case self cls print super
        """
    )

    static let bash: Set<String> = words(
        """
        if then else elif fi for while until do done case esac function in select \
        time return local export readonly declare typeset unset eval exec trap set \
        shift source alias echo printf read cd pwd exit true false
        """
    )

    static let sql: Set<String> = words(
        """
        select from where group by order having limit offset insert into values \
        update set delete create table alter drop index view join left right inner \
        outer full on as and or not null is exists between like ilike distinct \
        union all case when then else end primary key foreign references default \
        constraint unique check cascade with recursive returning begin commit \
        rollback transaction integer int text varchar char boolean date timestamp \
        numeric real serial bigint smallint json jsonb uuid
        """
    )

    private static func words(_ source: String) -> Set<String> {
        Set(
            source
                .replacingOccurrences(of: "\\\n", with: " ")
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
        )
    }
}

// MARK: - Scanner

private struct SyntaxScanner {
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

    private var current: Character? {
        index < code.endIndex ? code[index] : nil
    }

    private var previousCharacter: Character? {
        guard index > code.startIndex else { return nil }
        return code[code.index(before: index)]
    }

    private func peek(_ offset: Int) -> Character? {
        guard
            let position = code.index(index, offsetBy: offset, limitedBy: code.endIndex),
            position < code.endIndex
        else {
            return nil
        }
        return code[position]
    }

    private func starts(with prefix: String) -> Bool {
        code[index...].hasPrefix(prefix)
    }

    private mutating func advance(_ count: Int = 1) {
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

    private mutating func add(_ range: Range<String.Index>, _ kind: SyntaxKind) {
        guard range.lowerBound < range.upperBound else { return }

        if let last = tokens.last, last.kind == kind, last.range.upperBound == range.lowerBound {
            tokens[tokens.count - 1].range = last.range.lowerBound..<range.upperBound
        } else {
            tokens.append(SyntaxToken(range: range, kind: kind))
        }
    }

    // MARK: Comments

    private mutating func scanComment() -> Bool {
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

    private mutating func scanToEndOfLine() {
        let start = index
        while index < code.endIndex, code[index] != "\n" {
            advance()
        }
        add(start..<index, .comment)
    }

    private mutating func scanDelimited(open: String, close: String, kind: SyntaxKind) {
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

    private mutating func scanStringLiteral() -> Bool {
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

    private func regularQuote() -> String? {
        guard let character = current, character == "\"" || character == "'" else {
            return nil
        }
        return String(character)
    }

    private mutating func consumeString(delimiter: String, allowsNewlines: Bool) -> Bool {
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

    private mutating func scanStringContent(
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

    private mutating func scanNumber() {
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

    private mutating func scanIdentifier() {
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

    private mutating func scanShellVariable() {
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

    private mutating func scanAnnotation() -> Bool {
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

    // MARK: Markup

    private mutating func scanMarkupTag() {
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

    private mutating func scanCSSColorOrSelector() {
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

    private mutating func scanCSSSelector() {
        let start = index
        advance() // .
        while let character = current, isIdentifierPart(character) || character == "-" {
            advance()
        }
        add(start..<index, .type)
    }

    // MARK: YAML

    private var isValueBoundary: Bool {
        guard let previous = previousCharacter else { return true }
        return previous.isWhitespace || previous == ":" || previous == "-"
            || previous == "[" || previous == "{" || previous == ","
    }

    private func isYAMLKeyStart(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "-"
            || character == "\"" || character == "'"
    }

    private mutating func scanYAMLKey() -> Bool {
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

    private func isIdentifierStart(_ character: Character) -> Bool {
        character.isLetter || character == "_" || character == "$"
    }

    private func isIdentifierPart(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "$"
    }
}
