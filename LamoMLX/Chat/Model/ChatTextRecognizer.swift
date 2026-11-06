import CoreGraphics
import Foundation
import Vision

/// Extracts text from rendered pages and photos with the system OCR model.
/// Vision ships with the OS, so scanned documents become usable without
/// downloading another checkpoint, including on text-only variants.
nonisolated enum ChatTextRecognizer {
    /// Russian first, then English: documents are mostly Russian, while code
    /// screenshots and technical scans are usually English.
    private static let recognitionLanguages = ["ru-RU", "en-US"]

    static func recognizeText(in image: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = recognitionLanguages

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        let lines = (request.results ?? []).compactMap {
            $0.topCandidates(1).first?.string
        }
        let text = lines.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return text
    }
}
