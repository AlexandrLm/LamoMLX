import Foundation

/// Excel (`.xlsx`): one section and one table per sheet. Numbers come out as
/// they look on the screen where it changes their meaning: dates and percents.
nonisolated enum Spreadsheet {
    /// A sheet is read up to this many rows; a hundred thousand rows of
    /// readings are data for a calculator, not text to ask about.
    static let maxRows = 5_000

    static func read(_ archive: ZipArchive, title: String) throws -> ExtractedDocument? {
        let part = "xl/workbook.xml"
        guard let data = try archive.contents(of: part), let root = XMLTree.parse(data) else {
            return nil
        }
        let targets = try OfficeDocument.relationships(archive, of: part)
        let strings = try sharedStrings(archive)
        let formats = Formats(
            try archive.contents(of: "xl/styles.xml").flatMap(XMLTree.parse),
            startsIn1904: root.first("workbookPr")?.attributes["date1904"] == "1")

        var blocks: [SourceBlock] = []
        for sheet in root.first("sheets")?.all("sheet") ?? [] {
            guard sheet.attributes["state"] == nil || sheet.attributes["state"] == "visible",
                let target = sheet.attributes["r:id"].flatMap({ targets[$0]?.target }),
                let data = try archive.contents(of: target), let node = XMLTree.parse(data)
            else { continue }
            let rows = (node.first("sheetData")?.all("row") ?? []).prefix(maxRows)
                .map { cells($0, strings: strings, formats: formats) }
            let table = PipeTable.make(rows)
            guard !table.isEmpty else { continue }
            blocks.append(
                SourceBlock(
                    kind: .heading, level: 1,
                    text: sheet.attributes["name"] ?? String(localized: "Лист")))
            blocks.append(SourceBlock(kind: .table, text: table))
        }
        return ExtractedDocument(title: title, blocks: blocks)
    }

    private static func sharedStrings(_ archive: ZipArchive) throws -> [String] {
        guard let data = try archive.contents(of: "xl/sharedStrings.xml"),
            let root = XMLTree.parse(data)
        else { return [] }
        return root.all("si").map(text(of:))
    }

    /// Formatted text comes in runs; phonetic hints are not part of it.
    private static func text(of node: XMLTree) -> String {
        (node.first("t")?.text ?? "") + node.all("r").map { $0.first("t")?.text ?? "" }.joined()
    }

    private static func cells(
        _ row: XMLTree, strings: [String], formats: Formats
    ) -> [String] {
        var result: [String] = []
        for cell in row.all("c") {
            // Empty cells are left out of the file, so the column comes from
            // the address: "C7".
            let column = cell.attributes["r"].flatMap(columnIndex) ?? result.count
            guard column < 256 else { break }
            while result.count < column { result.append("") }
            let raw = cell.first("v")?.text ?? ""
            let value: String
            switch cell.attributes["t"] {
            case "s": value = Int(raw).flatMap { strings.indices.contains($0) ? strings[$0] : nil } ?? ""
            case "inlineStr": value = cell.first("is").map(text(of:)) ?? ""
            case "b": value = raw == "1" ? "✓" : "—"
            case "str", "e", "d": value = raw
            default: value = formats.string(raw, style: cell.attributes["s"].flatMap(Int.init))
            }
            result.append(value)
        }
        return result
    }

    static func columnIndex(_ address: String) -> Int? {
        let letters = address.prefix { $0.isLetter }.uppercased().unicodeScalars
        guard !letters.isEmpty, letters.count <= 3 else { return nil }
        return letters.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1
    }

    // MARK: - Number formats

    nonisolated struct Formats {
        private enum Kind { case plain, date, time, dateTime, percent }

        private var kinds: [Kind] = []
        private var epoch: Double

        init(_ root: XMLTree?, startsIn1904: Bool = false) {
            // Day 1 is January 1, 1900, and Excel believes in February 29, 1900.
            epoch = startsIn1904 ? 24_107 : 25_569
            guard let root else { return }
            var codes: [Int: String] = [:]
            for node in root.first("numFmts")?.all("numFmt") ?? [] {
                guard let id = node.attributes["numFmtId"].flatMap(Int.init) else { continue }
                codes[id] = node.attributes["formatCode"]
            }
            kinds = (root.first("cellXfs")?.all("xf") ?? []).map { node in
                let id = node.attributes["numFmtId"].flatMap(Int.init) ?? 0
                return Self.kind(id: id, code: codes[id])
            }
        }

        func string(_ raw: String, style: Int?) -> String {
            guard let number = Double(raw) else { return raw }
            let kind = style.flatMap { kinds.indices.contains($0) ? kinds[$0] : nil } ?? .plain
            switch kind {
            case .plain:
                return Self.plain(number)
            case .percent:
                return Self.plain(number * 100) + " %"
            case .date:
                return date(number, "yyyy-MM-dd")
            case .time:
                return date(number, "HH:mm")
            case .dateTime:
                return date(number, "yyyy-MM-dd HH:mm")
            }
        }

        private func date(_ days: Double, _ format: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = format
            return formatter.string(
                from: Date(timeIntervalSince1970: ((days - epoch) * 86_400).rounded()))
        }

        /// 0.30000000000000004 is how Excel stores 0.3.
        private static func plain(_ number: Double) -> String {
            guard number.isFinite, abs(number) < 1e15 else { return "\(number)" }
            if number == number.rounded() { return String(Int64(number)) }
            var text = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), number)
            while text.hasSuffix("0") { text.removeLast() }
            return text.hasSuffix(".") ? String(text.dropLast()) : text
        }

        private static func kind(id: Int, code: String?) -> Kind {
            switch id {
            case 9, 10: return .percent
            case 14...17: return .date
            case 18...21, 45...47: return .time
            case 22: return .dateTime
            default: break
            }
            guard let code else { return .plain }
            // Text in quotes, colours and currency in brackets are not codes.
            let bare = code.lowercased()
                .replacingOccurrences(of: #""[^"]*"|\[[^\]]*\]|\\."#, with: "", options: .regularExpression)
            if bare.contains("%") { return .percent }
            let hasDate = bare.contains("y") || bare.contains("d")
            let hasTime = bare.contains("h") || bare.contains("ss")
            if hasDate { return hasTime ? .dateTime : .date }
            return hasTime ? .time : .plain
        }
    }
}

// MARK: - CSV

/// Comma, semicolon or tab separated values. Read as prose, the rows run
/// together into one paragraph and no figure can be told from its neighbour.
nonisolated enum DelimitedTable {
    static func blocks(_ text: String) -> [SourceBlock]? {
        guard let separator = separator(in: text) else { return nil }
        let rows = rows(text, separator: separator).prefix(Spreadsheet.maxRows)
        let table = PipeTable.make(Array(rows))
        return table.isEmpty ? nil : [SourceBlock(kind: .table, text: table)]
    }

    /// The separator that splits the first lines most evenly. Excel writes
    /// semicolons where the comma is the decimal mark, as in Russian.
    static func separator(in text: String) -> Character? {
        let lines = text.split(whereSeparator: \.isNewline).prefix(20)
        guard !lines.isEmpty else { return nil }
        var best: (separator: Character, share: Int)?
        for candidate in [";", "\t", ","] as [Character] {
            let counts = lines.map { line in line.filter { $0 == candidate }.count }
            guard let first = counts.first, first > 0 else { continue }
            let share = counts.filter { $0 == first }.count
            if share > (best?.share ?? 0) { best = (candidate, share) }
        }
        return best?.separator
    }

    /// Quotes may hold separators, line breaks and doubled quotes.
    static func rows(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var isQuoted = false
        var iterator = text.makeIterator()
        var next = iterator.next()
        while let character = next {
            next = iterator.next()
            if isQuoted {
                if character != "\"" {
                    field.append(character)
                } else if next == "\"" {
                    field.append("\"")
                    next = iterator.next()
                } else {
                    isQuoted = false
                }
            } else if character == "\"", field.isEmpty {
                isQuoted = true
            } else if character == separator {
                row.append(field)
                field = ""
            } else if character.isNewline {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            } else {
                field.append(character)
            }
        }
        if !field.isEmpty || !row.isEmpty { rows.append(row + [field]) }
        return rows
    }
}
