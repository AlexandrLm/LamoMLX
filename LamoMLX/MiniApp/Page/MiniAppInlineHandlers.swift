import Foundation

/// Makes `onclick="remove(2)"` call the function of the page. Inside such an
/// attribute a browser first looks at the element and the document: `remove`
/// takes the button away and `open` erases the whole page. Models do not know
/// this, and nothing reports it.
nonisolated enum MiniAppInlineHandlers {
    /// Methods of buttons, fields, forms and the document whose names models
    /// like to give to functions.
    private static let shadowed = [
        "remove", "open", "close", "clear", "write", "select", "animate", "append", "prepend",
        "before", "after", "click", "focus", "blur", "scroll", "reset", "submit", "replaceWith",
        "matches", "closest", "contains", "normalize", "evaluate", "checkValidity",
    ]

    /// - Parameter sources: every file that may hold a handler or a function;
    ///   handlers are also written inside template strings.
    static func fixing(_ sources: [String]) -> [String] {
        let names = shadowed.filter { name in
            sources.contains { $0.contains("function \(name)(") || $0.contains("function \(name) (") }
        }
        guard !names.isEmpty else { return sources }
        // The attribute up to the call; a call through an object is meant.
        guard
            let call = try? NSRegularExpression(
                pattern: #"(\bon[a-z]+\s*=\s*\\?["'][^"'>]*?)(?<![\w.$])(\#(names.joined(separator: "|")))\s*\("#)
        else { return sources }
        return sources.map { source in
            call.stringByReplacingMatches(
                in: source, range: source.fullRange, withTemplate: "$1window.$2(")
        }
    }
}
