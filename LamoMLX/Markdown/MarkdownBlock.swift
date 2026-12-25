import Foundation

/// One block of Markdown parsed from a model answer.
struct MarkdownBlock: Identifiable, Equatable {
    struct Item: Equatable {
        var text: String
        let depth: Int
        /// The item's own number. A list can mix kinds when nested, e.g.
        /// bullets under a numbered step, so the marker is chosen per item:
        /// a number means an ordered marker, `nil` a bullet.
        let number: Int?
        /// `true`/`false` for a task-list item, `nil` for ordinary items.
        let checked: Bool?

        init(text: String, depth: Int, number: Int?, checked: Bool? = nil) {
            self.text = text
            self.depth = depth
            self.number = number
            self.checked = checked
        }
    }

    enum Kind: Equatable {
        case paragraph(String)
        case heading(level: Int, text: String)
        case bulletList([Item])
        case numberedList([Item])
        /// Quote content is kept as Markdown source: the renderer parses it
        /// again, so lists and code inside a quote keep their formatting.
        case quote(String)
        /// GitHub-style alert: `> [!NOTE]`, `> [!WARNING]` and friends.
        case callout(MarkdownCallout, title: String?, text: String)
        /// Display math: `$$ … $$` or `\[ … \]`. Holds the raw LaTeX.
        case math(String)
        case code(language: String?, code: String)
        case table(MarkdownTable)
        case rule
    }

    let id: Int
    let kind: Kind
    /// Optional project-relative path from the fence info, e.g.
    /// ` ```js path="src/app.js" `.
    let filePath: String?

    init(id: Int, kind: Kind, filePath: String? = nil) {
        self.id = id
        self.kind = kind
        self.filePath = filePath
    }
}

/// The five alert kinds GitHub and most chat UIs understand.
enum MarkdownCallout: String, CaseIterable {
    case note
    case tip
    case important
    case warning
    case caution

    /// Reads `[!NOTE]` (any case) from the first line of a quote.
    init?(marker: String) {
        let trimmed = marker.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[!"), trimmed.hasSuffix("]") else { return nil }
        let name = trimmed.dropFirst(2).dropLast().lowercased()
        switch name {
        case "note", "info": self = .note
        case "tip", "hint": self = .tip
        case "important": self = .important
        case "warning", "warn", "attention": self = .warning
        case "caution", "danger", "error": self = .caution
        default: return nil
        }
    }
}
