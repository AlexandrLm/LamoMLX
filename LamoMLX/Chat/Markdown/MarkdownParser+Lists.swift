import Foundation

enum ListKind: Equatable {
    case bullet
    case numbered
}

struct ParsedListItem {
    let kind: ListKind
    let text: String
    let number: Int?
    let checked: Bool?
}

// MARK: - Lists

extension MarkdownParser {
    static func listItem(_ line: String) -> ParsedListItem? {
        for marker in ["- ", "* ", "+ ", "• "] {
            guard line.hasPrefix(marker) else { continue }
            return parsedListItem(
                kind: .bullet,
                text: String(line.dropFirst(marker.count)),
                number: nil
            )
        }

        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 9 else { return nil }

        let rest = line.dropFirst(digits.count)
        guard let separator = rest.first, separator == "." || separator == ")" else {
            return nil
        }

        let afterSeparator = rest.dropFirst()
        guard afterSeparator.first == " " else { return nil }

        return parsedListItem(
            kind: .numbered,
            text: String(afterSeparator),
            number: Int(digits)
        )
    }

    private static func parsedListItem(
        kind: ListKind,
        text: String,
        number: Int?
    ) -> ParsedListItem? {
        var body = text.trimmingCharacters(in: .whitespaces)
        var checked: Bool?

        if let task = taskState(body) {
            checked = task.checked
            body = task.text
        }

        guard !body.isEmpty || checked != nil else { return nil }
        return ParsedListItem(kind: kind, text: body, number: number, checked: checked)
    }

    /// `[ ]` / `[x]` right after a list marker marks a task item.
    private static func taskState(_ text: String) -> (checked: Bool, text: String)? {
        guard text.count >= 3, text.first == "[" else { return nil }
        let characters = Array(text.prefix(3))
        guard characters[2] == "]" else { return nil }

        let checked: Bool
        switch characters[1] {
        case " ": checked = false
        case "x", "X": checked = true
        default: return nil
        }

        let rest = text.dropFirst(3)
        if let first = rest.first, first != " " { return nil }
        return (checked, rest.trimmingCharacters(in: .whitespaces))
    }

    static func indentationWidth(_ line: String) -> Int {
        var width = 0
        for character in line {
            if character == " " {
                width += 1
            } else if character == "\t" {
                width += 4 - (width % 4)
            } else {
                break
            }
        }
        return width
    }
}

// MARK: - Incremental parsing support

extension MarkdownParser {
    /// True when a blank line does not end the surrounding list, so the
    /// incremental parser must not cut its stable prefix there.
    ///
    /// Answering `true` is always safe (the text is only parsed together);
    /// `false` must only be returned when the parser would end the list too.
    static func continuesAcrossBlankLine(
        previous: String,
        previousRaw: String,
        next: String,
        nextRaw: String
    ) -> Bool {
        let previousIsItem = listItem(previous) != nil
        let previousIsIndented = previousRaw.first == " " || previousRaw.first == "\t"
        guard previousIsItem || previousIsIndented else { return false }

        let nextIsIndented = nextRaw.first == " " || nextRaw.first == "\t"

        if let nextItem = listItem(next) {
            if let previousItem = listItem(previous), previousItem.kind == nextItem.kind {
                return true
            }
            // A nested item of another kind, or the next item after a nested
            // one, still belongs to the same list.
            return previousIsIndented || nextIsIndented
        }

        // An indented paragraph after a blank line is the item's second
        // paragraph.
        return nextIsIndented
    }

    /// True when `previous` is a list item (or its continuation) whose list may
    /// still receive more items after a trailing blank line.
    static func endsOpenList(previous: String, previousRaw: String) -> Bool {
        if listItem(previous) != nil { return true }
        return previousRaw.first == " " || previousRaw.first == "\t"
    }
}
