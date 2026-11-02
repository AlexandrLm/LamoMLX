/// One block of Markdown parsed from a model answer.
struct MarkdownBlock: Identifiable {
    struct Item: Identifiable {
        let id: Int
        var text: String
        let depth: Int
        let number: Int?
    }

    enum Kind {
        case paragraph(String)
        case heading(level: Int, text: String)
        case bulletList([Item])
        case numberedList([Item])
        case quote(String)
        case code(language: String?, code: String)
        case table(
            header: [String],
            alignments: [MarkdownTableAlignment],
            rows: [[String]]
        )
        case rule
    }

    let id: Int
    let kind: Kind
}

enum MarkdownTableAlignment: Equatable, Sendable {
    case leading
    case center
    case trailing
}
