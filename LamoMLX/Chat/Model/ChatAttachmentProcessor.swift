import CoreGraphics
import Foundation
import PDFKit
import UniformTypeIdentifiers

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

nonisolated enum ChatAttachmentError: LocalizedError {
    case unsupportedFormat(String)
    case tooLarge(name: String, limit: Int)
    case unreadable(String)
    case empty(String)
    case locked(String)
    case textBudgetExhausted
    case visionSlotsExhausted
    case noRecognizedText(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let name):
            return String(
                localized: "Формат файла «\(name)» не поддерживается.")
        case .tooLarge(let name, let limit):
            let size = ByteCountFormatter.string(
                fromByteCount: Int64(limit), countStyle: .file)
            return String(localized: "Файл «\(name)» больше \(size).")
        case .unreadable(let name):
            return String(localized: "Не удалось прочитать «\(name)».")
        case .empty(let name):
            return String(localized: "В «\(name)» нет текста.")
        case .locked(let name):
            return String(localized: "PDF «\(name)» защищён паролем.")
        case .textBudgetExhausted:
            return String(
                localized:
                    "Лимит текста для сообщения исчерпан. Отправьте файл отдельным сообщением."
            )
        case .visionSlotsExhausted:
            return String(
                localized:
                    "Лимит изображений и страниц PDF для сообщения исчерпан.")
        case .noRecognizedText(let name):
            return String(
                localized: "В «\(name)» не удалось распознать текст.")
        }
    }
}

/// Reads a picked file into the form the prompt and the vision encoder need.
///
/// The function is `nonisolated` and async, so file IO, PDF text extraction
/// and page rendering do not block the main actor while the composer shows its
/// progress state.
nonisolated enum ChatAttachmentProcessor {
    private static let maxScannedPages = 40
    private static let pageTextThreshold = 24
    private static let pdfRenderPixelSize = 1_280
    /// Scanned pages need more pixels than a vision preview: small print on an
    /// A4 page is around 200 DPI at this size, which is where Vision starts
    /// reading footnotes and table cells reliably.
    private static let ocrPagePixelSize = 2_600

    static func prepare(
        url: URL,
        allowsVision: Bool,
        textCharacterLimit: Int,
        imageSlots: Int
    ) async throws -> ChatAttachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }

        let values = try? url.resourceValues(forKeys: [
            .isDirectoryKey, .fileSizeKey, .contentTypeKey,
        ])
        if values?.isDirectory == true {
            throw ChatAttachmentError.unreadable(url.lastPathComponent)
        }
        guard let kind = ChatAttachmentSupport.kind(for: url) else {
            throw ChatAttachmentError.unsupportedFormat(url.lastPathComponent)
        }

        let byteCount = values?.fileSize ?? 0
        let limit = ChatAttachmentSupport.byteLimit(for: kind)
        if kind != .text, byteCount > limit {
            throw ChatAttachmentError.tooLarge(
                name: url.lastPathComponent, limit: limit)
        }

        switch kind {
        case .text:
            return try prepareText(
                url: url,
                byteCount: byteCount,
                characterLimit: textCharacterLimit)
        case .image:
            return try await prepareImage(
                data: Data(contentsOf: url, options: .mappedIfSafe),
                name: url.lastPathComponent,
                allowsVision: allowsVision,
                textCharacterLimit: textCharacterLimit,
                imageSlots: imageSlots)
        case .document:
            return try await prepareDocument(
                url: url,
                byteCount: byteCount,
                characterLimit: textCharacterLimit,
                allowsVision: allowsVision,
                imageSlots: imageSlots)
        }
    }

    // MARK: - Text and code

    private static func prepareText(
        url: URL,
        byteCount: Int,
        characterLimit: Int
    ) throws -> ChatAttachment {
        guard characterLimit >= ChatAttachmentSupport.minimumTextCharacters else {
            throw ChatAttachmentError.textBudgetExhausted
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let cap = ChatAttachmentSupport.maxTextBytes
        let data = try handle.read(upToCount: cap + 1) ?? Data()
        let byteCapped = data.count > cap

        guard let decoded = decodeText(data, truncatedTail: byteCapped) else {
            throw ChatAttachmentError.unreadable(url.lastPathComponent)
        }
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ChatAttachmentError.empty(url.lastPathComponent)
        }

        // `decoded` already covers only the capped read, so it is the source
        // for both notes: byte truncation happens before character clipping.
        let source = decoded
        let clipped = String(source.prefix(characterLimit))
        let truncated = byteCapped || clipped.count < source.count

        var text = clipped
        if truncated {
            if byteCapped {
                text += "\n\n[Large file; only the beginning is shown.]"
            } else {
                text +=
                    "\n\n[File truncated: showing \(clipped.count) of \(source.count) characters.]"
            }
        }

        return ChatAttachment(
            kind: .text,
            name: url.lastPathComponent,
            byteCount: byteCount > 0 ? byteCount : data.count,
            text: text,
            isTruncated: truncated)
    }

    /// UTF-8 first; Windows-1251 keeps older Russian source files readable.
    /// A NUL byte marks a binary file that the extension check let through.
    private static func decodeText(_ data: Data, truncatedTail: Bool) -> String? {
        guard !data.contains(0) else { return nil }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }

        // The byte cap can cut a multi-byte character in half. Dropping up to
        // three trailing bytes recovers the rest as UTF-8 instead of falling
        // through to a single-byte encoding and garbling the whole file.
        if truncatedTail {
            for dropped in 1...3 where data.count > dropped {
                if let utf8 = String(data: data.dropLast(dropped), encoding: .utf8) {
                    return utf8
                }
            }
        }

        for encoding in [String.Encoding.windowsCP1251, .isoLatin1] {
            if let text = String(data: data, encoding: encoding) { return text }
        }
        return nil
    }

    // MARK: - Photos

    /// Used by the file picker, the photo picker and the camera. With a vision
    /// model the photo stays an image; with a text model it becomes OCR text.
    static func prepareImage(
        data: Data,
        name: String,
        allowsVision: Bool,
        textCharacterLimit: Int,
        imageSlots: Int
    ) async throws -> ChatAttachment {
        let limit = ChatAttachmentSupport.maxImageBytes
        guard data.count <= limit else {
            throw ChatAttachmentError.tooLarge(name: name, limit: limit)
        }

        if allowsVision {
            guard imageSlots > 0 else {
                throw ChatAttachmentError.visionSlotsExhausted
            }
            guard let image = ChatImage.prepare(data) else {
                throw ChatAttachmentError.unreadable(name)
            }
            return ChatAttachment(
                kind: .image,
                name: name,
                byteCount: data.count,
                images: [image])
        }

        guard textCharacterLimit >= ChatAttachmentSupport.minimumTextCharacters
        else {
            throw ChatAttachmentError.textBudgetExhausted
        }
        guard let image = ChatImage.cgImage(from: data) else {
            throw ChatAttachmentError.unreadable(name)
        }
        guard let recognized = await ChatTextRecognizer.recognizeText(in: image)
        else {
            throw ChatAttachmentError.noRecognizedText(name)
        }

        let clipped = String(recognized.prefix(textCharacterLimit))
        let truncated = clipped.count < recognized.count
        var text = clipped
        if truncated {
            text +=
                "\n\n[Text partially recognized: showing \(clipped.count) of \(recognized.count) characters.]"
        }
        // The encoder never sees this copy: it exists so the transcript still
        // shows the photo that produced the OCR text.
        let preview = ChatImage.prepare(image, maxPixelSize: 640)
        return ChatAttachment(
            kind: .image,
            name: name,
            byteCount: data.count,
            text: text,
            images: [],
            preview: preview,
            isTruncated: truncated)
    }

    // MARK: - PDF

    private static func prepareDocument(
        url: URL,
        byteCount: Int,
        characterLimit: Int,
        allowsVision: Bool,
        imageSlots: Int
    ) async throws -> ChatAttachment {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let limit = ChatAttachmentSupport.maxDocumentBytes
        guard data.count <= limit else {
            throw ChatAttachmentError.tooLarge(
                name: url.lastPathComponent, limit: limit)
        }
        guard let document = PDFDocument(data: data) else {
            throw ChatAttachmentError.unreadable(url.lastPathComponent)
        }
        guard !document.isLocked else {
            throw ChatAttachmentError.locked(url.lastPathComponent)
        }
        let pageCount = document.pageCount
        guard pageCount > 0 else {
            throw ChatAttachmentError.empty(url.lastPathComponent)
        }

        let textLimit = max(0, characterLimit)
        let imageLimit = allowsVision ? max(0, imageSlots) : 0
        var blocks: [String] = []
        var images: [ChatImage] = []
        var used = 0
        var truncated = false
        var sawText = false

        let pageLimit = min(pageCount, maxScannedPages)
        for index in 0..<pageLimit {
            let hasTextBudget = used + 64 < textLimit
            let hasImageBudget = images.count < imageLimit
            if !hasTextBudget, !hasImageBudget {
                truncated = true
                break
            }

            guard let page = document.page(at: index) else { continue }
            let pageText = (page.string ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !pageText.isEmpty { sawText = true }

            if pageText.count >= pageTextThreshold, hasTextBudget {
                appendPageText(
                    pageText,
                    pageNumber: index + 1,
                    ocr: false,
                    textLimit: textLimit,
                    used: &used,
                    blocks: &blocks,
                    truncated: &truncated)
            } else if allowsVision {
                if hasImageBudget, let image = render(page: page) {
                    images.append(image)
                } else if !pageText.isEmpty, hasTextBudget {
                    // A short text layer still carries a heading or a label;
                    // keep it instead of dropping the page when image slots
                    // are full.
                    appendPageText(
                        pageText,
                        pageNumber: index + 1,
                        ocr: false,
                        textLimit: textLimit,
                        used: &used,
                        blocks: &blocks,
                        truncated: &truncated)
                } else {
                    truncated = true
                }
            } else if hasTextBudget {
                let recognized: String?
                if let image = renderImage(
                    page: page, maxPixelSize: ocrPagePixelSize)
                {
                    recognized = await ChatTextRecognizer.recognizeDocument(
                        in: image)
                } else {
                    recognized = nil
                }

                if let recognized {
                    sawText = true
                    appendPageText(
                        recognized,
                        pageNumber: index + 1,
                        ocr: true,
                        textLimit: textLimit,
                        used: &used,
                        blocks: &blocks,
                        truncated: &truncated)
                } else if !pageText.isEmpty {
                    appendPageText(
                        pageText,
                        pageNumber: index + 1,
                        ocr: false,
                        textLimit: textLimit,
                        used: &used,
                        blocks: &blocks,
                        truncated: &truncated)
                } else {
                    truncated = true
                }
            } else {
                truncated = true
            }
        }
        if pageCount > pageLimit { truncated = true }

        let text = blocks.joined()
        guard !text.isEmpty || !images.isEmpty else {
            if sawText { throw ChatAttachmentError.textBudgetExhausted }
            if allowsVision, imageSlots <= 0 {
                throw ChatAttachmentError.visionSlotsExhausted
            }
            throw ChatAttachmentError.noRecognizedText(url.lastPathComponent)
        }

        return ChatAttachment(
            kind: .document,
            name: url.lastPathComponent,
            byteCount: byteCount > 0 ? byteCount : data.count,
            text: text.isEmpty ? nil : text,
            images: images,
            pageCount: pageCount,
            isTruncated: truncated)
    }

    /// Appends one page with the same header and clipping rules for both the
    /// PDF text layer and OCR text.
    private static func appendPageText(
        _ pageText: String,
        pageNumber: Int,
        ocr: Bool,
        textLimit: Int,
        used: inout Int,
        blocks: inout [String],
        truncated: inout Bool
    ) {
        let header =
            "\n--- page \(pageNumber)\(ocr ? " (OCR)" : "") ---\n"
        let available = textLimit - used - header.count
        if available <= 32 {
            truncated = true
            return
        }
        if pageText.count <= available {
            blocks.append(header + pageText)
            used += header.count + pageText.count
        } else {
            blocks.append(
                header + String(pageText.prefix(available))
                    + "\n[Page truncated]")
            used = textLimit
            truncated = true
        }
    }

    /// PDFKit handles page rotation and crop boxes, so the rendered image has
    /// the same orientation the reader sees.
    private static func renderImage(
        page: PDFPage,
        maxPixelSize: Int
    ) -> CGImage? {
        let bounds = page.bounds(for: .cropBox)
        let longest = max(bounds.width, bounds.height)
        guard longest > 0 else { return nil }

        // A 2× cap kept an A4 page at roughly 144 DPI. Four times the longest
        // side lets OCR use the full 2600 px budget without huge pages
        // allocating unbounded bitmaps.
        let scale = min(4, CGFloat(maxPixelSize) / longest)
        let size = CGSize(
            width: max(1, bounds.width * scale),
            height: max(1, bounds.height * scale))
        let thumbnail = page.thumbnail(of: size, for: .cropBox)

        #if os(iOS)
            return thumbnail.cgImage
        #elseif os(macOS)
            return thumbnail.cgImage(
                forProposedRect: nil, context: nil, hints: nil)
        #endif
    }

    /// `ChatImage` downsizes and encodes the bitmap as JPEG for the model and
    /// the chat history.
    private static func render(page: PDFPage) -> ChatImage? {
        guard
            let image = renderImage(
                page: page, maxPixelSize: pdfRenderPixelSize)
        else { return nil }
        return ChatImage.prepare(image, maxPixelSize: pdfRenderPixelSize)
    }
}
