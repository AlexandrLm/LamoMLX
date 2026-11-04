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
    case visionRequired(String)
    case tooLarge(name: String, limit: Int)
    case unreadable(String)
    case empty(String)
    case locked(String)
    case textBudgetExhausted
    case visionSlotsExhausted

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let name):
            return String(
                localized: "Формат файла «\(name)» не поддерживается.")
        case .visionRequired(let kind):
            return String(
                localized: "\(kind) можно приложить только к модели, которая понимает изображения."
            )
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
        guard kind == .text || allowsVision else {
            throw ChatAttachmentError.visionRequired(
                kind == .document ? "PDF" : String(localized: "Изображение"))
        }
        if kind == .image, imageSlots <= 0 {
            throw ChatAttachmentError.visionSlotsExhausted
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
            return try prepareImage(url: url, byteCount: byteCount)
        case .document:
            return try prepareDocument(
                url: url,
                byteCount: byteCount,
                characterLimit: textCharacterLimit,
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
                text += "\n\n[Файл большой; показано начало.]"
            } else {
                text +=
                    "\n\n[Файл обрезан: показано \(clipped.count) из \(source.count) символов.]"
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

    private static func prepareImage(
        url: URL,
        byteCount: Int
    ) throws -> ChatAttachment {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let limit = ChatAttachmentSupport.maxImageBytes
        guard data.count <= limit else {
            throw ChatAttachmentError.tooLarge(
                name: url.lastPathComponent, limit: limit)
        }
        guard let image = ChatImage.prepare(data) else {
            throw ChatAttachmentError.unreadable(url.lastPathComponent)
        }
        return ChatAttachment(
            kind: .image,
            name: url.lastPathComponent,
            byteCount: byteCount > 0 ? byteCount : data.count,
            images: [image])
    }

    // MARK: - PDF

    private static func prepareDocument(
        url: URL,
        byteCount: Int,
        characterLimit: Int,
        imageSlots: Int
    ) throws -> ChatAttachment {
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
        let imageLimit = max(0, imageSlots)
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
                let header = "\n--- страница \(index + 1) ---\n"
                let available = textLimit - used - header.count
                if available <= 32 {
                    truncated = true
                } else if pageText.count <= available {
                    blocks.append(header + pageText)
                    used += header.count + pageText.count
                } else {
                    blocks.append(
                        header + String(pageText.prefix(available))
                            + "\n[Страница обрезана]")
                    used = textLimit
                    truncated = true
                }
            } else if pageText.count < pageTextThreshold, hasImageBudget,
                let image = render(page: page)
            {
                images.append(image)
            } else if !pageText.isEmpty, hasTextBudget {
                // A short text layer still carries a heading or a label; keep
                // it instead of dropping the page when image slots are full.
                let header = "\n--- страница \(index + 1) ---\n"
                let available = textLimit - used - header.count
                if available > 32 {
                    let slice = String(pageText.prefix(available))
                    blocks.append(header + slice)
                    used += header.count + slice.count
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
            if imageSlots <= 0 { throw ChatAttachmentError.visionSlotsExhausted }
            throw ChatAttachmentError.empty(url.lastPathComponent)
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

    /// PDFKit handles page rotation and crop boxes, so the rendered image has
    /// the same orientation the reader sees. `ChatImage` downsizes and encodes
    /// the bitmap as JPEG.
    private static func render(page: PDFPage) -> ChatImage? {
        let bounds = page.bounds(for: .cropBox)
        let longest = max(bounds.width, bounds.height)
        guard longest > 0 else { return nil }

        let scale = min(2, CGFloat(pdfRenderPixelSize) / longest)
        let size = CGSize(
            width: max(1, bounds.width * scale),
            height: max(1, bounds.height * scale))
        let thumbnail = page.thumbnail(of: size, for: .cropBox)

        #if os(iOS)
            guard let cgImage = thumbnail.cgImage else { return nil }
        #elseif os(macOS)
            guard
                let cgImage = thumbnail.cgImage(
                    forProposedRect: nil, context: nil, hints: nil)
            else { return nil }
        #endif

        return ChatImage.prepare(cgImage, maxPixelSize: pdfRenderPixelSize)
    }
}
