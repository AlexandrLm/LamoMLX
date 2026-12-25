import CoreGraphics
import Foundation
import Vision

/// Extracts text from rendered pages and photos with the system OCR model.
/// Vision ships with the OS, so scanned documents become usable without
/// downloading another checkpoint, including on text-only variants.
nonisolated enum ChatTextRecognizer {
    /// Russian first, then English: documents are mostly Russian, while code
    /// screenshots and technical scans are usually English. The pair stays
    /// explicit so recognition and correction use the same models on every
    /// device.
    private static let recognitionLanguages: [Locale.Language] = [
        Locale.Language(identifier: "ru-RU"),
        Locale.Language(identifier: "en-US"),
    ]

    /// Line-by-line OCR for photos and screenshots. Lines keep their order and
    /// indentation, which matters for code screenshots and short labels.
    static func recognizeText(in image: CGImage) async -> String? {
        guard !Task.isCancelled else { return nil }

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = recognitionLanguages
        // Do not guess from very short strings: Cyrillic and Latin have many
        // identical-looking letters, while the two-language pair is enough
        // for the documents this app is built around.
        request.automaticallyDetectsLanguage = false

        do {
            let observations = try await request.perform(on: image)
            let lines = observations.compactMap {
                $0.topCandidates(1).first?.string
            }
            return normalized(lines.joined(separator: "\n"))
        } catch {
            return nil
        }
    }

    /// Paragraph-aware OCR for scanned PDF pages. A document request restores
    /// multi-line paragraphs and reading order, so the text model gets prose
    /// instead of a stream of unrelated lines. Pages without document
    /// structure fall back to line recognition.
    static func recognizeDocument(in image: CGImage) async -> String? {
        guard !Task.isCancelled else { return nil }

        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.useLanguageCorrection = true
        request.textRecognitionOptions.recognitionLanguages = recognitionLanguages

        if let observations = try? await request.perform(on: image),
            let document = observations.first?.document
        {
            if let text = documentText(from: document) {
                return text
            }
        }

        // A page that is not recognized as a document (a single label, a
        // diagram, a receipt fragment) still has usable text.
        guard !Task.isCancelled else { return nil }
        return await recognizeText(in: image)
    }

    /// `paragraphs` includes every table cell as a separate block, which turns
    /// a row into a vertical list of values. Replace cell blocks with rows from
    /// `tables` and keep prose in its original order.
    private static func documentText(
        from document: DocumentObservation.Container
    ) -> String? {
        let paragraphs = document.paragraphs
            .map(\.transcript)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let tables: [(cells: Set<String>, lines: [String])] = document.tables.map {
            table -> (cells: Set<String>, lines: [String]) in
            let rows: [(cells: [String], line: String)] = table.rows.compactMap {
                row -> (cells: [String], line: String)? in
                let cells = row
                    .map { cell in
                        cell.content.text.transcript
                            .replacingOccurrences(of: "\u{00A0}", with: " ")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    .filter { !$0.isEmpty }
                guard !cells.isEmpty else { return nil }
                return (cells, cells.joined(separator: " | "))
            }
            return (Set(rows.flatMap { $0.cells }), rows.map { $0.line })
        }

        var blocks: [String] = []
        var insertedTables = Set<Int>()
        for paragraph in paragraphs {
            if let table = tables.firstIndex(where: { $0.cells.contains(paragraph) }) {
                if insertedTables.insert(table).inserted {
                    blocks.append(contentsOf: tables[table].lines)
                }
            } else {
                blocks.append(paragraph)
            }
        }
        for (index, table) in tables.enumerated() where !insertedTables.contains(index) {
            blocks.append(contentsOf: table.lines)
        }

        return normalized(blocks.joined(separator: "\n\n"))
    }

    /// Vision returns non-breaking spaces and may leave blank edges around a
    /// page. Normalize those before the text reaches the prompt.
    private static func normalized(_ text: String) -> String? {
        let cleaned = text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
