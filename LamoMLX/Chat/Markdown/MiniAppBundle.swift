import Foundation

/// Several fences from one answer that together make a mini app: HTML for the
/// document, CSS for its styles and JavaScript for its behavior.
///
/// One HTML block plus at least one CSS/JS block is treated as one app. More
/// than one HTML block is ambiguous, so those stay as ordinary code blocks.
struct MiniAppBundle {
    let html: String
    let styles: [String]
    let scripts: [String]
    let memberBlockIDs: Set<Int>
    let firstBlockID: Int

    init?(blocks: [MarkdownBlock]) {
        var htmlBlocks: [(id: Int, code: String)] = []
        var styleBlocks: [(id: Int, code: String)] = []
        var scriptBlocks: [(id: Int, code: String)] = []

        for block in blocks {
            guard case .code(let language, let code) = block.kind else { continue }
            guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }

            switch Self.kind(language: language, code: code) {
            case .html:
                htmlBlocks.append((block.id, code))
            case .css:
                styleBlocks.append((block.id, code))
            case .script:
                scriptBlocks.append((block.id, code))
            case nil:
                break
            }
        }

        guard htmlBlocks.count == 1,
            !styleBlocks.isEmpty || !scriptBlocks.isEmpty
        else { return nil }

        html = htmlBlocks[0].code
        styles = styleBlocks.map(\.code)
        scripts = scriptBlocks.map(\.code)

        let ids = Set(
            htmlBlocks.map(\.id)
                + styleBlocks.map(\.id)
                + scriptBlocks.map(\.id))
        memberBlockIDs = ids
        firstBlockID = ids.min() ?? htmlBlocks[0].id
    }

    var page: String {
        MiniAppDocument.page(from: html, styles: styles, scripts: scripts)
    }

    var summary: String {
        var parts = ["HTML"]
        if !styles.isEmpty { parts.append("CSS") }
        if !scripts.isEmpty { parts.append("JS") }
        return parts.joined(separator: " + ")
    }

    private enum Kind {
        case html
        case css
        case script
    }

    private static func kind(language: String?, code: String) -> Kind? {
        let normalized = language?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch normalized {
        case "html", "htm", "xhtml", "html5":
            return .html
        case "css":
            return .css
        case "js", "javascript", "mjs":
            return .script
        default:
            return MiniAppDocument.isRunnable(language: nil, code: code)
                ? .html : nil
        }
    }
}
