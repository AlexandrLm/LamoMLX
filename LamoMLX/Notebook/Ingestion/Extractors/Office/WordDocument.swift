import Foundation

/// Word (`.docx`): headings by style and outline level, clause numbers that
/// Word computes on the fly, lists and tables.
nonisolated enum WordDocument {
    static func read(_ archive: ZipArchive, title: String) throws -> ExtractedDocument? {
        guard let data = try archive.contents(of: "word/document.xml"),
            let body = XMLTree.parse(data)?.first("body")
        else { return nil }
        let styles = Styles(try archive.contents(of: "word/styles.xml").flatMap(XMLTree.parse))
        var reader = Reader(
            styles: styles,
            numbering: Numbering(
                try archive.contents(of: "word/numbering.xml").flatMap(XMLTree.parse)))
        reader.read(body)
        return ExtractedDocument(title: title, blocks: reader.blocks)
    }

    // MARK: - Body

    private nonisolated struct Reader {
        let styles: Styles
        var numbering: Numbering
        var blocks: [SourceBlock] = []

        mutating func read(_ container: XMLTree) {
            for node in container.children {
                switch node.name {
                case "p": readParagraph(node)
                case "tbl": readTable(node)
                // Content controls and tracked insertions wrap real content.
                case "sdt": if let content = node.first("sdtContent") { read(content) }
                case "ins", "smartTag", "customXml": read(node)
                default: break
                }
            }
        }

        private mutating func readParagraph(_ node: XMLTree) {
            let properties = node.first("pPr")
            let style = styles[properties?.first("pStyle")?.value]
            // The number is counted even when the paragraph is empty.
            let marker = marker(properties, style: style)
            let text = WordDocument.text(of: node)
            guard !text.isEmpty else { return }

            let ownLevel = properties?.first("outlineLvl")?.value.flatMap(Int.init)
            if let level = ownLevel ?? style.outlineLevel, level < 9, text.count <= 250 {
                let number = marker.map { $0.isBullet ? "" : $0.text + " " } ?? ""
                blocks.append(
                    SourceBlock(kind: .heading, level: min(level + 1, 6), text: number + text))
            } else if let marker {
                // A numbered clause of a contract is a paragraph of its own;
                // the number is what people ask about ("пункт 3.2").
                blocks.append(SourceBlock(kind: .listItem, text: marker.text + " " + text))
            } else {
                blocks.append(SourceBlock(kind: .paragraph, text: text))
            }
        }

        private mutating func marker(
            _ properties: XMLTree?, style: Styles.Style
        ) -> Numbering.Marker? {
            let own = properties?.first("numPr")
            let list = own?.first("numId")?.value ?? style.listID
            let level =
                own?.first("ilvl")?.value.flatMap(Int.init) ?? style.listLevel ?? 0
            // "0" switches the numbering of the style off.
            guard let list, list != "0" else { return nil }
            return numbering.next(list: list, level: level)
        }

        private mutating func readTable(_ node: XMLTree) {
            var rows: [[String]] = []
            for row in node.all("tr") {
                var cells: [String] = []
                for cell in row.all("tc") {
                    cells.append(cellText(cell))
                    let span = cell.at("tcPr", "gridSpan")?.value.flatMap(Int.init) ?? 1
                    if span > 1 {
                        cells.append(contentsOf: repeatElement("", count: min(span, 40) - 1))
                    }
                }
                rows.append(cells)
            }
            // A table of one cell is a frame around text.
            if rows.count == 1, rows[0].filter({ !$0.isEmpty }).count == 1 {
                blocks.append(
                    SourceBlock(kind: .paragraph, text: rows[0].first { !$0.isEmpty } ?? ""))
                return
            }
            let table = PipeTable.make(rows)
            if !table.isEmpty { blocks.append(SourceBlock(kind: .table, text: table)) }
        }

        private mutating func cellText(_ cell: XMLTree) -> String {
            var parts: [String] = []
            for paragraph in cell.descendants("p") {
                let properties = paragraph.first("pPr")
                let marker = marker(properties, style: styles[properties?.first("pStyle")?.value])
                let text = WordDocument.text(of: paragraph)
                guard !text.isEmpty else { continue }
                parts.append(marker.map { $0.isBullet ? text : $0.text + " " + text } ?? text)
            }
            return parts.joined(separator: " ")
        }
    }

    /// The visible text of a paragraph: tracked deletions, field codes and
    /// the second copy of a drawing for old versions of Word are left out.
    private static func text(of node: XMLTree) -> String {
        var result = ""
        func walk(_ node: XMLTree) {
            for child in node.children {
                switch child.name {
                case "t": result += child.text
                case "tab", "br", "cr": result += " "
                case "noBreakHyphen": result += "-"
                case "del", "moveFrom", "instrText", "Fallback", "pPr", "rPr": break
                default: walk(child)
                }
            }
        }
        walk(node)
        return TextCleaner.normalize(result, keepNewlines: false)
    }

    // MARK: - Styles

    private nonisolated struct Styles {
        struct Style {
            var outlineLevel: Int?
            var listID: String?
            var listLevel: Int?
        }

        private var styles: [String: Style] = [:]
        private var defaultStyle = Style()

        init(_ root: XMLTree?) {
            guard let root else { return }
            let nodes = root.all("style").filter { $0.attributes["type"] != "character" }
            let byID = Dictionary(
                nodes.compactMap { node in node.attributes["styleId"].map { ($0, node) } },
                uniquingKeysWith: { first, _ in first })
            for (id, node) in byID {
                styles[id] = Self.resolve(node, in: byID)
                if node.attributes["default"] == "1" { defaultStyle = styles[id] ?? Style() }
            }
        }

        subscript(_ id: String?) -> Style { id.flatMap { styles[$0] } ?? defaultStyle }

        /// Properties are inherited through `basedOn`.
        private static func resolve(_ node: XMLTree, in all: [String: XMLTree]) -> Style {
            var style = Style()
            var current: XMLTree? = node
            var steps = 0
            while let node = current, steps < 12 {
                let properties = node.first("pPr")
                if style.outlineLevel == nil {
                    style.outlineLevel =
                        properties?.first("outlineLvl")?.value.flatMap(Int.init)
                        ?? headingLevel(node.first("name")?.value)
                }
                if style.listID == nil, let list = properties?.first("numPr") {
                    style.listID = list.first("numId")?.value
                    style.listLevel = list.first("ilvl")?.value.flatMap(Int.init)
                }
                current = node.first("basedOn")?.value.flatMap { all[$0] }
                steps += 1
            }
            return style
        }

        /// Built-in styles keep their English names in every language of Word.
        private static func headingLevel(_ name: String?) -> Int? {
            guard let name = name?.lowercased() else { return nil }
            if name == "title" { return 0 }
            for prefix in ["heading ", "заголовок "] where name.hasPrefix(prefix) {
                return Int(name.dropFirst(prefix.count)).map { $0 - 1 }
            }
            return nil
        }
    }

    // MARK: - Numbers

    /// The numbers Word shows in front of paragraphs. The file only says
    /// "level 1 of list 3"; the number itself has to be counted.
    nonisolated struct Numbering {
        struct Marker: Equatable {
            var text: String
            var isBullet: Bool
        }

        private struct Level {
            var format = "decimal"
            var pattern = ""
            var start = 1
        }

        private var levels: [String: [Int: Level]] = [:]
        private var abstractOf: [String: String] = [:]
        /// Lists that share an abstract definition continue one count.
        private var counters: [String: [Int: Int]] = [:]
        private var startsAgain: [String: [Int: Int]] = [:]

        init(_ root: XMLTree?) {
            guard let root else { return }
            for abstract in root.all("abstractNum") {
                guard let id = abstract.attributes["abstractNumId"] else { continue }
                for node in abstract.all("lvl") {
                    guard let index = node.attributes["ilvl"].flatMap(Int.init) else { continue }
                    levels[id, default: [:]][index] = Level(
                        format: node.first("numFmt")?.value ?? "decimal",
                        pattern: node.first("lvlText")?.value ?? "",
                        start: node.first("start")?.value.flatMap(Int.init) ?? 1)
                }
            }
            for list in root.all("num") {
                guard let id = list.attributes["numId"] else { continue }
                abstractOf[id] = list.first("abstractNumId")?.value
                for change in list.all("lvlOverride") {
                    guard let index = change.attributes["ilvl"].flatMap(Int.init),
                        let start = change.first("startOverride")?.value.flatMap(Int.init)
                    else { continue }
                    startsAgain[id, default: [:]][index] = start
                }
            }
        }

        mutating func next(list: String, level: Int) -> Marker? {
            guard let abstract = abstractOf[list], let definition = levels[abstract]?[level] else {
                return nil
            }
            if definition.format == "bullet" { return Marker(text: "-", isBullet: true) }
            if definition.format == "none" { return nil }
            var count = counters[abstract] ?? [:]
            if let start = startsAgain[list]?.removeValue(forKey: level) {
                count[level] = start
            } else {
                count[level] = (count[level] ?? definition.start - 1) + 1
            }
            for deeper in count.keys where deeper > level { count[deeper] = nil }
            counters[abstract] = count

            var text = definition.pattern
            for index in 0...max(level, 0) {
                let owner = levels[abstract]?[index]
                let value = count[index] ?? owner?.start ?? 1
                text = text.replacingOccurrences(
                    of: "%\(index + 1)",
                    with: Self.string(value, format: owner?.format ?? "decimal"))
            }
            text = text.trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : Marker(text: text, isBullet: false)
        }

        static func string(_ value: Int, format: String) -> String {
            switch format {
            case "lowerLetter": letter(value, in: "abcdefghijklmnopqrstuvwxyz")
            case "upperLetter": letter(value, in: "ABCDEFGHIJKLMNOPQRSTUVWXYZ")
            // Word skips ё, й, ъ, ы and ь in Russian lists.
            case "russianLower": letter(value, in: "абвгдежзиклмнопрстуфхцчшщэюя")
            case "russianUpper": letter(value, in: "АБВГДЕЖЗИКЛМНОПРСТУФХЦЧШЩЭЮЯ")
            case "lowerRoman": roman(value).lowercased()
            case "upperRoman": roman(value)
            case "decimalZero": value < 10 ? "0\(value)" : "\(value)"
            default: "\(value)"
            }
        }

        private static func letter(_ value: Int, in alphabet: String) -> String {
            guard value > 0 else { return "\(value)" }
            let letters = Array(alphabet)
            // After the last letter Word doubles them: z, aa, bb.
            return String(
                repeating: letters[(value - 1) % letters.count],
                count: min((value - 1) / letters.count + 1, 4))
        }

        private static func roman(_ value: Int) -> String {
            guard (1...3_999).contains(value) else { return "\(value)" }
            let digits = [
                (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
                (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I"),
            ]
            var rest = value
            var result = ""
            for (amount, digit) in digits {
                while rest >= amount {
                    result += digit
                    rest -= amount
                }
            }
            return result
        }
    }
}

// MARK: - OpenDocument

/// LibreOffice Writer (`.odt`).
nonisolated enum OpenDocumentText {
    static func read(_ archive: ZipArchive, title: String) throws -> ExtractedDocument? {
        guard let data = try archive.contents(of: "content.xml"),
            let body = XMLTree.parse(data)?.at("body", "text")
        else { return nil }
        var blocks: [SourceBlock] = []

        func readList(_ list: XMLTree) {
            for item in list.children where item.name == "list-item" || item.name == "list-header" {
                for child in item.children {
                    if child.name == "list" {
                        readList(child)
                    } else if child.name == "p" || child.name == "h" {
                        let text = text(of: child)
                        if !text.isEmpty {
                            blocks.append(SourceBlock(kind: .listItem, text: "- " + text))
                        }
                    }
                }
            }
        }

        func read(_ container: XMLTree) {
            for node in container.children {
                switch node.name {
                case "h":
                    let text = text(of: node)
                    let level = node.attributes["outline-level"].flatMap(Int.init) ?? 1
                    if !text.isEmpty {
                        blocks.append(
                            SourceBlock(kind: .heading, level: min(max(level, 1), 6), text: text))
                    }
                case "p":
                    let text = text(of: node)
                    if !text.isEmpty { blocks.append(SourceBlock(kind: .paragraph, text: text)) }
                case "list":
                    readList(node)
                case "table":
                    let rows = (node.all("table-header-rows").flatMap { $0.all("table-row") }
                        + node.all("table-row")).map { row in
                        row.children.filter { $0.name.hasSuffix("table-cell") }
                            .map { $0.descendants("p").map(text(of:)).joined(separator: " ") }
                    }
                    let table = PipeTable.make(rows)
                    if !table.isEmpty { blocks.append(SourceBlock(kind: .table, text: table)) }
                case "section", "index-body":
                    read(node)
                default:
                    break
                }
            }
        }

        read(body)
        return ExtractedDocument(title: title, blocks: blocks)
    }

    private static func text(of node: XMLTree) -> String {
        var result = ""
        func walk(_ node: XMLTree) {
            for child in node.children {
                switch child.name {
                case "#text": result += child.text
                case "s", "tab", "line-break": result += " "
                case "note", "annotation", "tracked-changes": break
                default: walk(child)
                }
            }
        }
        walk(node)
        return TextCleaner.normalize(result, keepNewlines: false)
    }
}
