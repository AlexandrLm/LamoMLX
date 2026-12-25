import SwiftUI

/// Token kinds, the color palette and the language tables the scanner reads.
/// Kept separate from the scanning loop: adding a language touches this file
/// only.

// MARK: - Tokens

struct SyntaxToken {
    var range: Range<String.Index>
    let kind: SyntaxKind
}

enum SyntaxKind {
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
enum SyntaxPalette {
    static let keyword = Color(light: 0x9B2393, dark: 0xC792EA)
    static let string = Color(light: 0x0B6B2F, dark: 0xA5E075)
    static let number = Color(light: 0x9A5B00, dark: 0xFFB86B)
    static let comment = Color(light: 0x8A8A8A, dark: 0x767676)
    static let type = Color(light: 0x0B5FA5, dark: 0x7DCFFF)
    static let function = Color(light: 0x005E8A, dark: 0x82D2FF)
    static let property = Color(light: 0x6A3EA1, dark: 0xC3A6FF)
}

// MARK: - Languages

enum SyntaxFamily {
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

struct SyntaxLanguage {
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

enum KeywordSets {
    static let cLike: Set<String> = words(
        """
        let var func function class struct enum protocol extension import export from \
        if else guard return for in while repeat switch case default break continue \
        defer do catch try throw throws async await actor some any where mutating \
        nonmutating static final override public internal fileopen \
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

    static func words(_ source: String) -> Set<String> {
        Set(
            source
                .replacingOccurrences(of: "\\\n", with: " ")
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
        )
    }
}
