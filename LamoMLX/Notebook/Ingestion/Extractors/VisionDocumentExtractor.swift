import CoreGraphics
import Foundation
import Vision

/// System OCR for scanned pages and photos, keeping structure: titles,
/// paragraphs, list items and tables, each with its box on the page.
nonisolated enum VisionDocumentExtractor {
    struct PageResult: Sendable {
        var blocks: [SourceBlock]
        /// Mean line confidence, 0...1.
        var confidence: Double
        var hasTables: Bool
    }

    private static let languages: [Locale.Language] = [
        Locale.Language(identifier: "ru-RU"),
        Locale.Language(identifier: "en-US"),
    ]

    /// Recognizes one page image. `page` is stored on every block.
    static func recognize(_ image: CGImage, page: Int?) async -> PageResult? {
        guard !Task.isCancelled else { return nil }

        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.useLanguageCorrection = true
        request.textRecognitionOptions.recognitionLanguages = languages

        guard let observation = try? await request.perform(on: image).first else {
            return await lineFallback(image, page: page)
        }
        let document = observation.document

        var items: [(y: Double, block: SourceBlock)] = []
        var confidences: [Double] = []
        var consumed = Set<String>()

        // Tables first: their cells also appear as paragraphs, which would
        // turn every row into a column of loose values.
        for table in document.tables {
            var rows: [String] = []
            for row in table.rows {
                let cells = row.map { cell in
                    cell.content.text.transcript
                        .replacingOccurrences(of: "\u{00A0}", with: " ")
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                for cell in cells where !cell.isEmpty { consumed.insert(cell) }
                guard cells.contains(where: { !$0.isEmpty }) else { continue }
                rows.append("| " + cells.joined(separator: " | ") + " |")
            }
            guard !rows.isEmpty else { continue }
            if rows.count > 1 {
                let columns = rows[0].filter { $0 == "|" }.count - 1
                let divider = "|" + Array(repeating: " --- |", count: max(1, columns)).joined()
                rows.insert(divider, at: 1)
            }
            let box = Self.box(table.boundingRegion.boundingBox)
            items.append(
                (box.y, SourceBlock(
                    kind: .table, text: rows.joined(separator: "\n"), page: page, box: box,
                    confidence: 0.9)))
        }

        if let title = document.title {
            let text = clean(title.transcript)
            if !text.isEmpty, !consumed.contains(text) {
                consumed.insert(text)
                let box = Self.box(title.boundingRegion.boundingBox)
                let confidence = meanConfidence(title.lines)
                confidences.append(confidence)
                items.append(
                    (box.y, SourceBlock(
                        kind: .heading, level: 1, text: text, page: page, box: box,
                        confidence: confidence)))
            }
        }

        for list in document.lists {
            for item in list.items {
                let text = clean(item.itemString)
                guard !text.isEmpty, !consumed.contains(text) else { continue }
                consumed.insert(text)
                let content = clean(item.content.text.transcript)
                consumed.insert(content)
                let box = Self.box(item.content.boundingRegion.boundingBox)
                items.append(
                    (box.y, SourceBlock(
                        kind: .listItem, text: text, page: page, box: box, confidence: 0.9)))
            }
        }

        for paragraph in document.paragraphs {
            let text = clean(paragraph.transcript)
            guard !text.isEmpty, !consumed.contains(text) else { continue }
            let box = Self.box(paragraph.boundingRegion.boundingBox)
            let confidence = meanConfidence(paragraph.lines)
            confidences.append(confidence)
            let kind: BlockKind = looksLikeHeading(text, lines: paragraph.lines.count)
                ? .heading : .paragraph
            items.append(
                (box.y, SourceBlock(
                    kind: kind, level: kind == .heading ? 2 : 0, text: text, page: page,
                    box: box, confidence: confidence)))
        }

        guard !items.isEmpty else { return await lineFallback(image, page: page) }

        // Reading order: Vision returns paragraphs in order, but tables and
        // lists were collected separately. Sort by the top edge, keeping the
        // original order for blocks on the same line.
        let ordered = items.enumerated()
            .sorted { lhs, rhs in
                if abs(lhs.element.y - rhs.element.y) < 0.004 {
                    return lhs.offset < rhs.offset
                }
                return lhs.element.y < rhs.element.y
            }
            .map(\.element.block)

        let confidence =
            confidences.isEmpty ? 0.8 : confidences.reduce(0, +) / Double(confidences.count)
        return PageResult(
            blocks: ordered, confidence: confidence, hasTables: !document.tables.isEmpty)
    }

    /// A photo of a label or a diagram is not a "document"; read its lines.
    private static func lineFallback(_ image: CGImage, page: Int?) async -> PageResult? {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages
        request.automaticallyDetectsLanguage = false
        guard let observations = try? await request.perform(on: image), !observations.isEmpty
        else { return nil }

        var blocks: [SourceBlock] = []
        var confidences: [Double] = []
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = clean(candidate.string)
            guard !text.isEmpty else { continue }
            confidences.append(Double(candidate.confidence))
            blocks.append(
                SourceBlock(
                    kind: .paragraph, text: text, page: page,
                    box: box(observation.boundingBox),
                    confidence: Double(candidate.confidence)))
        }
        guard !blocks.isEmpty else { return nil }
        // Merge consecutive lines into paragraphs by vertical gap.
        let merged = mergeLines(blocks)
        let confidence = confidences.reduce(0, +) / Double(max(1, confidences.count))
        return PageResult(blocks: merged, confidence: confidence, hasTables: false)
    }

    private static func mergeLines(_ lines: [SourceBlock]) -> [SourceBlock] {
        var result: [SourceBlock] = []
        for line in lines {
            guard var last = result.last, let lastBox = last.box, let box = line.box else {
                result.append(line)
                continue
            }
            let gap = box.y - (lastBox.y + lastBox.height)
            if gap < lastBox.height * 0.8 {
                last.text = TextStructureParser.joinLines([last.text, line.text])
                last.box = lastBox.union(box)
                last.confidence = min(last.confidence, line.confidence)
                result[result.count - 1] = last
            } else {
                result.append(line)
            }
        }
        return result
    }

    private static func looksLikeHeading(_ text: String, lines: Int) -> Bool {
        guard lines <= 2, text.count <= 90, let last = text.last,
            !".,;:!?…".contains(last)
        else { return false }
        if TextStructureParser.numberedHeadingDepth(text) != nil { return true }
        let letters = text.filter(\.isLetter)
        return letters.count >= 4 && letters == letters.uppercased()
            && letters != letters.lowercased()
    }

    private static func meanConfidence(_ lines: [RecognizedTextObservation]) -> Double {
        let values = lines.compactMap { $0.topCandidates(1).first.map { Double($0.confidence) } }
        guard !values.isEmpty else { return 0.8 }
        return values.reduce(0, +) / Double(values.count)
    }

    /// Vision rectangles are normalized with a lower-left origin; blocks use
    /// a top-left origin like PDF selections after normalization.
    static func box(_ rect: NormalizedRect) -> BlockBox {
        let r = rect.cgRect
        return BlockBox(
            x: Double(r.minX), y: Double(1 - r.maxY),
            width: Double(r.width), height: Double(r.height))
    }

    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Chooses the recognizer for a page without a text layer. The OCR model is
/// used only when the source asks for it and it is downloaded; any failure
/// falls back to Vision, so a source never ends up empty because of it.
nonisolated enum PageRecognizer {
    static func recognize(
        _ image: CGImage, page: Int, mode: OCRMode
    ) async -> (VisionDocumentExtractor.PageResult, PageOrigin)? {
        if mode == .model, DocumentOCREngine.isDownloaded(),
            let result = await DocumentOCREngine.shared.recognize(image, page: page)
        {
            return (result, .ocrModel)
        }
        guard let result = await VisionDocumentExtractor.recognize(image, page: page) else {
            return nil
        }
        return (result, .vision)
    }
}
