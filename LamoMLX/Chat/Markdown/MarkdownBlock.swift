/// One block of Markdown parsed from a model answer.
struct MarkdownBlock: Identifiable {
    struct Item {
        var text: String
        let depth: Int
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

    enum Kind {
        case paragraph(String)
        case heading(level: Int, text: String)
        case bulletList([Item])
        case numberedList([Item])
        case quote(String)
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
