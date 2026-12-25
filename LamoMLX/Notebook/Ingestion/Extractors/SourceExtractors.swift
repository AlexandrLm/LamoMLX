import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

nonisolated enum NotebookIngestionError: LocalizedError, Equatable {
    case unsupported(String)
    case unreadable(String)
    case locked(String)
    case empty(String)
    case tooLarge(String)
    case duplicate(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let name):
            String(localized: "Формат «\(name)» не поддерживается.")
        case .unreadable(let name):
            String(localized: "Не удалось прочитать «\(name)».")
        case .locked(let name):
            String(localized: "PDF «\(name)» защищён паролем.")
        case .empty(let name):
            String(localized: "В «\(name)» не нашлось текста.")
        case .tooLarge(let name):
            String(localized: "Файл «\(name)» слишком большой.")
        case .duplicate(let name):
            String(localized: "«\(name)» уже есть в этом блокноте.")
        case .network(let reason):
            String(localized: "Не удалось загрузить страницу: \(reason)")
        }
    }
}

/// Picks the extractor for a file and returns its document model.
nonisolated enum SourceExtractor {
    /// Largest file accepted as a source.
    static let maxFileBytes = 300 * 1024 * 1024

    static func kind(for url: URL) -> SourceKind? {
        let type = UTType(filenameExtension: url.pathExtension.lowercased())
        if let type {
            if type.conforms(to: .pdf) { return .pdf }
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .html) || type.conforms(to: .rtf) || type.conforms(to: .rtfd)
            {
                return .text
            }
        }
        let ext = url.pathExtension.lowercased()
        if OfficeDocument.extensions.contains(ext) || FileTextExtractor.isRichText(ext) {
            return .text
        }
        switch ext {
        case "md", "markdown", "mdown": return .markdown
        case "csv", "tsv": return .text
        default: break
        }
        if let type, type.conforms(to: .text) || type.conforms(to: .sourceCode) {
            return .text
        }
        return nil
    }

    static func extract(
        url: URL,
        kind: SourceKind,
        title: String,
        ocrMode: OCRMode = .system,
        progress: @Sendable (PDFDocumentExtractor.Progress) -> Void
    ) async throws -> ExtractedDocument {
        switch kind {
        case .pdf:
            return try await PDFDocumentExtractor.extract(
                url: url, title: title, ocrMode: ocrMode, progress: progress)
        case .image:
            return try await ImageSourceExtractor.extract(url: url, title: title, ocrMode: ocrMode)
        case .markdown, .text, .note:
            return try FileTextExtractor.extract(url: url, kind: kind, title: title)
        case .web:
            throw NotebookIngestionError.unsupported(title)
        }
    }
}

// MARK: - Text files

nonisolated enum FileTextExtractor {
    static func extract(url: URL, kind: SourceKind, title: String) throws -> ExtractedDocument {
        let ext = url.pathExtension.lowercased()
        if OfficeDocument.extensions.contains(ext) {
            return try OfficeDocument.extract(url: url, title: title)
        }

        let blocks: [SourceBlock]
        if ["html", "htm", "xhtml"].contains(ext) {
            blocks = TextStructureParser.parse(
                HTMLStructure.markdown(from: try string(url, title: title)), isMarkdown: true)
        } else if isRichText(ext) {
            // The text system puts every paragraph on a line of its own.
            guard
                let attributed = try? NSAttributedString(
                    url: url, options: [:], documentAttributes: nil)
            else { throw NotebookIngestionError.unreadable(title) }
            blocks = TextStructureParser.parse(
                attributed.string, isMarkdown: false, linesAreParagraphs: true)
        } else {
            let text = try string(url, title: title)
            if kind == .text, isCode(ext) {
                blocks = [SourceBlock(kind: .code, text: text)]
            } else if ["csv", "tsv"].contains(ext), let table = DelimitedTable.blocks(text) {
                blocks = table
            } else {
                blocks = TextStructureParser.parse(text, isMarkdown: kind == .markdown)
            }
        }
        guard blocks.contains(where: { !$0.text.isEmpty }) else {
            throw NotebookIngestionError.empty(title)
        }
        return ExtractedDocument(title: title, blocks: blocks)
    }

    private static func string(_ url: URL, title: String) throws -> String {
        guard let data = try? Data(contentsOf: url), let text = decode(data) else {
            throw NotebookIngestionError.unreadable(title)
        }
        return text
    }

    /// Nil for a file that is not text. Windows-1251 gives a letter to almost
    /// every byte, so without this check an archive or a photo with a wrong
    /// extension became a source full of noise.
    static func decode(_ data: Data) -> String? {
        let start = data.prefix(4_096)
        let hasUTF16Mark = start.starts(with: [0xFF, 0xFE]) || start.starts(with: [0xFE, 0xFF])
        if !hasUTF16Mark {
            let control = start.filter { $0 < 0x20 && ![0x09, 0x0A, 0x0C, 0x0D, 0x1B].contains($0) }
            if start.contains(0) || control.count * 50 > start.count { return nil }
        }
        let encodings: [String.Encoding] =
            hasUTF16Mark ? [.utf16] : [.utf8, .windowsCP1251, .isoLatin1]
        for encoding in encodings {
            if let text = String(data: data, encoding: encoding),
                !text.isEmpty, !text.contains("\u{FFFD}")
            {
                return text
            }
        }
        return nil
    }

    /// Formats only the system text reader understands. iOS has no reader for
    /// the old binary `.doc`.
    static func isRichText(_ ext: String) -> Bool {
        #if os(macOS)
            ["rtf", "rtfd", "doc"].contains(ext)
        #else
            ["rtf", "rtfd"].contains(ext)
        #endif
    }

    private static func isCode(_ ext: String) -> Bool {
        [
            "swift", "py", "js", "ts", "tsx", "jsx", "java", "kt", "c", "h", "m", "mm", "cpp",
            "hpp", "cs", "go", "rs", "rb", "php", "sh", "sql", "json", "yaml", "yml", "toml",
            "xml", "css", "scss",
        ].contains(ext)
    }
}

// MARK: - HTML

/// Minimal HTML-to-Markdown pass: headings, list items and paragraphs. The
/// rest of the cleanup is the same as for chat links (`WebText`).
nonisolated enum HTMLStructure {
    static func markdown(from html: String) -> String {
        var source = tables(in: mainContent(html))
        for level in 1...4 {
            source = replace(
                source, #"(?is)<h\#(level)\b[^>]*>"#,
                "\n\n" + String(repeating: "#", count: level) + " ")
            source = replace(source, #"(?is)</h\#(level)>"#, "\n\n")
        }
        source = replace(source, #"(?is)<h[56]\b[^>]*>"#, "\n\n#### ")
        source = replace(source, #"(?is)</h[56]>"#, "\n\n")
        source = replace(source, #"(?is)<li\b[^>]*>"#, "\n- ")
        source = replace(source, #"(?is)</(p|div|blockquote|section|article)>"#, "\n\n")
        source = replace(source, #"(?is)<p\b[^>]*>"#, "\n\n")
        let cleaned = WebText.clean(source)
        // `clean` collapses runs of spaces, which would break "## " markers
        // only if they were followed by tags; restore blank lines around them.
        return cleaned
            .replacingOccurrences(of: "\n#", with: "\n\n#")
            .replacingOccurrences(of: "\n\n\n", with: "\n\n")
    }

    static func title(from html: String) -> String {
        WebText.title(from: html)
    }

    /// Replaces every `<table>` with a pipe table, so tables survive the tag
    /// stripping and become their own chunks. Spans are expanded with empty
    /// cells; the first row is the header.
    static func tables(in html: String) -> String {
        guard html.range(of: "<table", options: .caseInsensitive) != nil,
            let regex = try? NSRegularExpression(pattern: #"(?is)<table\b[^>]*>(.*?)</table>"#)
        else { return html }
        var result = html
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        for match in matches.reversed() {
            guard let whole = Range(match.range, in: result),
                let body = Range(match.range(at: 1), in: result)
            else { continue }
            let table = pipeTable(String(result[body]))
            result.replaceSubrange(whole, with: table.isEmpty ? "" : "\n\n" + table + "\n\n")
        }
        return result
    }

    static func pipeTable(_ body: String) -> String {
        let rows = WebText.captures(in: body, pattern: #"(?is)<tr\b[^>]*>(.*?)</tr>"#)
            .compactMap(\.first)
        var grid: [[String]] = []
        for row in rows {
            guard let cellRegex = try? NSRegularExpression(
                pattern: #"(?is)<t([dh])\b([^>]*)>(.*?)</t[dh]>"#)
            else { continue }
            var cells: [String] = []
            for match in cellRegex.matches(in: row, range: NSRange(row.startIndex..., in: row)) {
                guard let attributes = Range(match.range(at: 2), in: row),
                    let content = Range(match.range(at: 3), in: row)
                else { continue }
                let text = WebText.clean(String(row[content]))
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "|", with: "\\|")
                    .trimmingCharacters(in: .whitespaces)
                cells.append(text)
                let span = WebText.captures(
                    in: String(row[attributes]), pattern: #"colspan\s*=\s*"?(\d+)"#
                ).first?.first.flatMap(Int.init) ?? 1
                if span > 1 { cells.append(contentsOf: repeatElement("", count: min(span, 20) - 1)) }
            }
            if !cells.isEmpty { grid.append(cells) }
        }
        guard !grid.isEmpty else { return "" }
        let width = grid.map(\.count).max() ?? 0
        let padded = grid.map { $0 + Array(repeating: "", count: width - $0.count) }
        var lines = ["| " + padded[0].joined(separator: " | ") + " |"]
        lines.append("|" + Array(repeating: " --- |", count: width).joined())
        for row in padded.dropFirst() {
            lines.append("| " + row.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }

    private static func mainContent(_ html: String) -> String {
        for pattern in [#"(?is)<main\b[^>]*>(.*?)</main>"#, #"(?is)<article\b[^>]*>(.*?)</article>"#] {
            if let capture = WebText.captures(in: html, pattern: pattern).first?.first,
                capture.count > 800
            {
                return capture
            }
        }
        return html
    }

    private static func replace(_ text: String, _ pattern: String, _ template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(
            in: text, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: template))
    }
}

// MARK: - Web pages

nonisolated enum WebSourceExtractor {
    struct Result: Sendable {
        var document: ExtractedDocument
        var finalURL: String
        var html: Data
    }

    static func extract(url: URL) async throws -> Result {
        guard NetworkSafety.isAllowed(url) else {
            throw NotebookIngestionError.network(String(localized: "адрес недоступен"))
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await ToolSupport.fetch(url, timeout: 20)
        } catch {
            throw NotebookIngestionError.network(error.localizedDescription)
        }
        let finalURL = response.url ?? url
        guard NetworkSafety.isAllowed(finalURL) else {
            throw NotebookIngestionError.network(String(localized: "адрес недоступен"))
        }
        guard let html = WebText.decode(data, response: response) else {
            throw NotebookIngestionError.unsupported(url.absoluteString)
        }
        let isHTML = WebText.isHTML(response)
        let title =
            isHTML
            ? ToolSupport.shortened(HTMLStructure.title(from: html), limit: 180)
            : ""
        let text = isHTML ? HTMLStructure.markdown(from: html) : html
        let blocks = TextStructureParser.parse(text, isMarkdown: isHTML)
        guard blocks.reduce(0, { $0 + $1.text.count }) >= 80 else {
            throw NotebookIngestionError.empty(finalURL.absoluteString)
        }
        let resolvedTitle = title.isEmpty ? (finalURL.host() ?? finalURL.absoluteString) : title
        return Result(
            document: ExtractedDocument(title: resolvedTitle, blocks: blocks),
            finalURL: finalURL.absoluteString,
            html: data)
    }
}

// MARK: - Images

nonisolated enum ImageSourceExtractor {
    static func extract(
        url: URL, title: String, ocrMode: OCRMode = .system
    ) async throws -> ExtractedDocument {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw NotebookIngestionError.unreadable(title)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: PDFDocumentExtractor.ocrPixelSize,
        ]
        guard
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw NotebookIngestionError.unreadable(title) }

        guard let (result, origin) = await PageRecognizer.recognize(image, page: 0, mode: ocrMode),
            !result.blocks.isEmpty
        else { throw NotebookIngestionError.empty(title) }
        let page = SourcePage(
            index: 0, width: Double(image.width), height: Double(image.height),
            origin: origin, quality: result.confidence, hasVisualContent: true)
        return ExtractedDocument(title: title, pages: [page], blocks: result.blocks)
    }
}
