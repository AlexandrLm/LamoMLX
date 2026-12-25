import Foundation

/// PowerPoint (`.pptx`). Every slide is a page, its title a heading, and the
/// speaker's notes follow the slide: they often hold what the slide only hints
/// at.
nonisolated enum SlideDeck {
    static func read(_ archive: ZipArchive, title: String) throws -> ExtractedDocument? {
        let part = "ppt/presentation.xml"
        guard let data = try archive.contents(of: part), let root = XMLTree.parse(data) else {
            return nil
        }
        let targets = try OfficeDocument.relationships(archive, of: part)
        let slides = root.first("sldIdLst")?.all("sldId").compactMap { node in
            node.attributes["r:id"].flatMap { targets[$0]?.target }
        } ?? []

        var blocks: [SourceBlock] = []
        var pages: [SourcePage] = []
        for (index, slide) in slides.enumerated() {
            pages.append(
                SourcePage(
                    index: index, width: 0, height: 0, origin: .plain, quality: 1,
                    hasVisualContent: false))
            guard let data = try archive.contents(of: slide), let node = XMLTree.parse(data),
                let shapes = node.at("cSld", "spTree")
            else { continue }
            let content = blocksOf(shapes, page: index)
            // A slide without a title still starts a section of its own.
            if content.first?.kind != .heading {
                blocks.append(
                    SourceBlock(
                        kind: .heading, level: 1, text: String(localized: "Слайд \(index + 1)"),
                        page: index))
            }
            blocks.append(contentsOf: content)
            blocks.append(contentsOf: try notes(of: slide, in: archive, page: index))
        }
        return ExtractedDocument(title: title, pages: pages, blocks: blocks)
    }

    private static func blocksOf(_ shapes: XMLTree, page: Int) -> [SourceBlock] {
        var heading: SourceBlock?
        var body: [SourceBlock] = []

        func read(_ container: XMLTree) {
            for node in container.children {
                switch node.name {
                case "sp":
                    let role = node.at("nvSpPr", "nvPr", "ph")?.attributes["type"]
                    // Date, footer and number repeat on every slide.
                    if ["dt", "ftr", "sldNum"].contains(role) { continue }
                    let lines = paragraphs(node.first("txBody"))
                    guard !lines.isEmpty else { continue }
                    if heading == nil, role == "title" || role == "ctrTitle" {
                        heading = SourceBlock(
                            kind: .heading, level: 1, text: lines.joined(separator: " "),
                            page: page)
                    } else {
                        let isList = lines.count > 1
                        body += lines.map {
                            SourceBlock(
                                kind: isList ? .listItem : .paragraph,
                                text: isList ? "- " + $0 : $0, page: page)
                        }
                    }
                case "grpSp":
                    read(node)
                case "graphicFrame":
                    for table in node.descendants("tbl") {
                        let rows = table.all("tr").map { row in
                            row.all("tc").map { cell in
                                paragraphs(cell.first("txBody")).joined(separator: " ")
                            }
                        }
                        let text = PipeTable.make(rows)
                        if !text.isEmpty {
                            body.append(SourceBlock(kind: .table, text: text, page: page))
                        }
                    }
                default:
                    break
                }
            }
        }

        read(shapes)
        return (heading.map { [$0] } ?? []) + body
    }

    private static func paragraphs(_ body: XMLTree?) -> [String] {
        (body?.all("p") ?? []).compactMap { paragraph in
            var text = ""
            for part in paragraph.children {
                switch part.name {
                case "r", "fld": text += part.first("t")?.text ?? ""
                case "br": text += " "
                default: break
                }
            }
            let line = TextCleaner.normalize(text, keepNewlines: false)
            return line.isEmpty ? nil : line
        }
    }

    private static func notes(
        of slide: String, in archive: ZipArchive, page: Int
    ) throws -> [SourceBlock] {
        let targets = try OfficeDocument.relationships(archive, of: slide)
        guard let part = targets.values.first(where: { $0.type.hasSuffix("/notesSlide") })?.target,
            let data = try archive.contents(of: part), let root = XMLTree.parse(data)
        else { return [] }
        let lines = root.descendants("sp").filter {
            $0.at("nvSpPr", "nvPr", "ph")?.attributes["type"] == "body"
        }.flatMap { paragraphs($0.first("txBody")) }
        guard !lines.isEmpty else { return [] }
        return [
            SourceBlock(
                kind: .paragraph,
                text: String(localized: "Заметки к слайду: \(lines.joined(separator: " "))"),
                page: page)
        ]
    }
}
