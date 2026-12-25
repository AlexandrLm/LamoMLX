import Foundation

/// Word, PowerPoint, Excel, OpenDocument and EPUB files, read from their XML.
///
/// The system can read Word files on the Mac only, and as a flat string:
/// headings, tables and the numbers of clauses are lost. The notebook finds
/// passages by section and by table row, so the structure matters more than
/// the look.
nonisolated enum OfficeDocument {
    static let extensions: Set<String> = [
        "docx", "docm", "dotx", "pptx", "pptm", "ppsx", "xlsx", "xlsm", "odt", "epub",
    ]

    static func extract(url: URL, title: String) throws -> ExtractedDocument {
        let archive: ZipArchive
        do {
            archive = try ZipArchive(url: url)
        } catch ZipArchive.Failure.notAnArchive {
            // A Word file with a password is not a ZIP archive.
            throw NotebookIngestionError.unreadable(title)
        }
        let document: ExtractedDocument?
        do {
            switch url.pathExtension.lowercased() {
            case "docx", "docm", "dotx": document = try WordDocument.read(archive, title: title)
            case "pptx", "pptm", "ppsx": document = try SlideDeck.read(archive, title: title)
            case "xlsx", "xlsm": document = try Spreadsheet.read(archive, title: title)
            case "odt": document = try OpenDocumentText.read(archive, title: title)
            case "epub": document = try EPUBBook.read(archive, title: title)
            default: throw NotebookIngestionError.unsupported(title)
            }
        } catch ZipArchive.Failure.tooLarge {
            throw NotebookIngestionError.tooLarge(title)
        } catch is ZipArchive.Failure {
            throw NotebookIngestionError.unreadable(title)
        }
        guard let document else { throw NotebookIngestionError.unreadable(title) }
        guard document.blocks.contains(where: { !$0.text.isEmpty }) else {
            throw NotebookIngestionError.empty(title)
        }
        return document
    }

    /// `rId5` → the part it points to, relative to the folder of the owner.
    static func relationships(
        _ archive: ZipArchive, of part: String
    ) throws -> [String: (target: String, type: String)] {
        let folder = (part as NSString).deletingLastPathComponent
        let name = (part as NSString).lastPathComponent
        let path = (folder.isEmpty ? "" : folder + "/") + "_rels/" + name + ".rels"
        guard let data = try archive.contents(of: path), let root = XMLTree.parse(data) else {
            return [:]
        }
        var result: [String: (String, String)] = [:]
        for item in root.all("Relationship") {
            guard let id = item.attributes["Id"], let target = item.attributes["Target"],
                item.attributes["TargetMode"] != "External"
            else { continue }
            result[id] = (resolve(target, in: folder), item.attributes["Type"] ?? "")
        }
        return result
    }

    /// "../media/a.xml" in "ppt/slides" → "ppt/media/a.xml".
    static func resolve(_ target: String, in folder: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var parts = folder.split(separator: "/").map(String.init)
        for part in target.split(separator: "/") {
            switch part {
            case ".": break
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }
}

/// Rows of cells as a Markdown table, the form in which every extractor keeps
/// tables.
nonisolated enum PipeTable {
    /// Empty when there is nothing in the cells. Empty rows and columns that
    /// are empty in every row are dropped.
    static func make(_ rows: [[String]]) -> String {
        let cleaned = rows.map { $0.map(cell) }
            .filter { row in row.contains { !$0.isEmpty } }
        guard !cleaned.isEmpty else { return "" }
        let width = cleaned.map(\.count).max() ?? 0
        let padded = cleaned.map { $0 + Array(repeating: "", count: width - $0.count) }
        let columns = (0..<width).filter { column in padded.contains { !$0[column].isEmpty } }
        guard !columns.isEmpty else { return "" }
        var lines = padded.map { row in
            "| " + columns.map { row[$0] }.joined(separator: " | ") + " |"
        }
        lines.insert("|" + String(repeating: " --- |", count: columns.count), at: 1)
        return lines.joined(separator: "\n")
    }

    private static func cell(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "|", with: "\\|")
            .trimmingCharacters(in: .whitespaces)
    }
}
