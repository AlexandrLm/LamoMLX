import CoreGraphics
import Foundation
import PDFKit

#if os(iOS)
    import UIKit
    private typealias PlatformFont = UIFont
#elseif os(macOS)
    import AppKit
    private typealias PlatformFont = NSFont
#endif

/// Reads a PDF into blocks. Pages with a usable text layer keep the exact
/// text and get headings from font size and weight; pages without one, or
/// with a broken font encoding, go through Vision OCR.
nonisolated enum PDFDocumentExtractor {
    /// Pages are OCR'd at this size: enough for 9-pt text on A4.
    static let ocrPixelSize = 2_600

    struct Progress: Sendable {
        var page: Int
        var pageCount: Int
        var isRecognizing: Bool
    }

    /// Scanned pages drawn before the CoreGraphics document is reopened.
    static let reopenEvery = 24

    static func extract(
        url: URL,
        title: String,
        ocrMode: OCRMode = .system,
        progress: @Sendable (Progress) -> Void
    ) async throws -> ExtractedDocument {
        guard let document = PDFDocument(url: url) else {
            throw NotebookIngestionError.unreadable(title)
        }
        if document.isLocked, !document.unlock(withPassword: "") {
            throw NotebookIngestionError.locked(title)
        }
        let pageCount = document.pageCount
        guard pageCount > 0 else { throw NotebookIngestionError.empty(title) }

        // Pass 1: lines with font metrics for every text-layer page, so the
        // body size is measured over the whole document, not per page.
        var layouts: [Int: [PDFLine]] = [:]
        var sizeHistogram: [Int: Int] = [:]
        var pages: [SourcePage] = []
        var scanned: [Int] = []

        for index in 0..<pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .cropBox)
            let text = page.string ?? ""
            let quality = TextLayerQuality.score(text)
            pages.append(
                SourcePage(
                    index: index, width: Double(bounds.width), height: Double(bounds.height),
                    origin: .textLayer, quality: quality, hasVisualContent: false))
            if quality >= TextLayerQuality.acceptable {
                let lines = lines(on: page, index: index)
                layouts[index] = lines
                for line in lines {
                    sizeHistogram[Int((line.fontSize * 2).rounded()), default: 0] +=
                        line.text.count
                }
            } else {
                scanned.append(index)
            }
            if index % 8 == 0 {
                progress(Progress(page: index, pageCount: pageCount, isRecognizing: false))
            }
        }

        let bodySize =
            Double(sizeHistogram.max(by: { $0.value < $1.value })?.key ?? 22) / 2
        let headingSizes = headingLevels(histogram: sizeHistogram, bodySize: bodySize)

        var blocksByPage: [Int: [SourceBlock]] = [:]
        for (index, lines) in layouts {
            guard let page = document.page(at: index) else { continue }
            let result = blocks(
                from: lines, page: page, index: index, bodySize: bodySize,
                headingSizes: headingSizes)
            blocksByPage[index] = result.blocks
            if result.looksTabular, index < pages.count {
                pages[index].hasVisualContent = true
            }
        }

        // Pass 2: OCR for pages without a usable text layer. Pages are drawn
        // through CoreGraphics, not `PDFPage.thumbnail`: PDFKit keeps every
        // decoded scan it has drawn for the document's lifetime (~4 MB a page
        // on a 300-page book). The CG document is reopened every few pages
        // for the same reason.
        var renderer = scanned.isEmpty ? nil : CGPDFDocument(url as CFURL)
        for (position, index) in scanned.enumerated() {
            try Task.checkCancellation()
            progress(Progress(page: position, pageCount: scanned.count, isRecognizing: true))
            if position > 0, position % Self.reopenEvery == 0 {
                renderer = CGPDFDocument(url as CFURL)
            }
            guard let page = document.page(at: index),
                let image = renderer.flatMap({
                    PDFPageRenderer.image(document: $0, index: index, maxPixelSize: ocrPixelSize)
                }) ?? PDFPageRenderer.image(page: page, maxPixelSize: ocrPixelSize)
            else { continue }
            let rotated = page.rotation % 360 != 0
            if let (result, origin) = await PageRecognizer.recognize(
                image, page: index, mode: ocrMode)
            {
                blocksByPage[index] = rotated
                    ? result.blocks.map { var b = $0; b.box = nil; return b } : result.blocks
                pages[index].origin = origin
                pages[index].quality = result.confidence
                pages[index].hasVisualContent = result.hasTables
            } else {
                pages[index].origin = .vision
                pages[index].quality = 0
            }
        }

        var blocks: [SourceBlock] = []
        for index in 0..<pageCount {
            blocks.append(contentsOf: blocksByPage[index] ?? [])
        }

        let outline = outlineEntries(document)
        let documentTitle =
            (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)
            .flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        // Without a title attribute, a short heading on the first page names
        // the document better than its file name.
        let firstHeading = blocks.first {
            $0.kind == .heading && ($0.page ?? 0) == 0 && $0.text.count <= 120
        }?.text
        let resolved = documentTitle.flatMap { $0.count > 3 ? $0 : nil } ?? firstHeading ?? title
        return ExtractedDocument(
            title: resolved, pages: pages, blocks: blocks, outline: outline)
    }

    // MARK: - Lines

    struct PDFLine {
        var text: String
        var range: NSRange
        var fontSize: Double
        var isBold: Bool
    }

    private static func lines(on page: PDFPage, index: Int) -> [PDFLine] {
        guard let attributed = page.attributedString else {
            return plainLines(page.string ?? "")
        }
        let string = attributed.string as NSString
        var result: [PDFLine] = []
        var location = 0
        while location < string.length {
            let lineRange = string.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(lineRange)
            let raw = string.substring(with: lineRange)
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                result.append(PDFLine(text: "", range: lineRange, fontSize: 0, isBold: false))
                continue
            }
            var size: CGFloat = 0
            var boldCharacters = 0
            attributed.enumerateAttribute(.font, in: lineRange) { value, range, _ in
                guard let font = value as? PlatformFont else { return }
                size = max(size, font.pointSize)
                if isBold(font) { boldCharacters += range.length }
            }
            result.append(
                PDFLine(
                    text: text, range: lineRange, fontSize: Double(size),
                    isBold: boldCharacters * 2 >= max(1, text.count)))
        }
        return result
    }

    private static func plainLines(_ text: String) -> [PDFLine] {
        text.components(separatedBy: "\n").map {
            PDFLine(
                text: $0.trimmingCharacters(in: .whitespaces), range: NSRange(location: 0, length: 0),
                fontSize: 0, isBold: false)
        }
    }

    private static func isBold(_ font: PlatformFont) -> Bool {
        let name = font.fontName.lowercased()
        if name.contains("bold") || name.contains("black") || name.contains("heavy")
            || name.contains("semibold") || name.contains("demi")
        {
            return true
        }
        #if os(iOS)
            return font.fontDescriptor.symbolicTraits.contains(.traitBold)
        #else
            return font.fontDescriptor.symbolicTraits.contains(.bold)
        #endif
    }

    /// Distinct font sizes clearly above the body size become heading levels,
    /// largest first. Sizes used for long runs of text are body variants, not
    /// headings, so only rare sizes qualify.
    private static func headingLevels(histogram: [Int: Int], bodySize: Double) -> [Double] {
        let total = histogram.values.reduce(0, +)
        return histogram
            .filter { key, count in
                let size = Double(key) / 2
                return size >= bodySize * 1.12 && Double(count) < Double(total) * 0.15
            }
            .map { Double($0.key) / 2 }
            .sorted(by: >)
            .prefix(4)
            .map { $0 }
    }

    // MARK: - Blocks

    private static func blocks(
        from lines: [PDFLine],
        page: PDFPage,
        index: Int,
        bodySize: Double,
        headingSizes: [Double]
    ) -> (blocks: [SourceBlock], looksTabular: Bool) {
        let bounds = page.bounds(for: .cropBox)
        var blocks: [SourceBlock] = []
        var paragraph: [PDFLine] = []
        var numericLines = 0
        let typicalLength = median(lines.map(\.text.count).filter { $0 > 20 }) ?? 60

        func box(for lines: [PDFLine]) -> BlockBox? {
            guard let first = lines.first, let last = lines.last, first.range.length > 0
            else { return nil }
            let range = NSRange(
                location: first.range.location,
                length: NSMaxRange(last.range) - first.range.location)
            guard let selection = page.selection(for: range) else { return nil }
            let rect = selection.bounds(for: page)
            guard rect.width > 0, rect.height > 0, bounds.width > 0, bounds.height > 0
            else { return nil }
            return BlockBox(
                x: Double((rect.minX - bounds.minX) / bounds.width),
                y: Double((bounds.maxY - rect.maxY) / bounds.height),
                width: Double(rect.width / bounds.width),
                height: Double(rect.height / bounds.height))
        }

        func flush() {
            guard !paragraph.isEmpty else { return }
            let text = TextStructureParser.joinLines(paragraph.map(\.text))
            if !text.isEmpty {
                let kind: BlockKind =
                    TextStructureParser.listItem(text) != nil ? .listItem : .paragraph
                blocks.append(
                    SourceBlock(kind: kind, text: text, page: index, box: box(for: paragraph)))
            }
            paragraph.removeAll()
        }

        for (position, line) in lines.enumerated() {
            if line.text.isEmpty {
                flush()
                continue
            }
            if isNumericRow(line.text) { numericLines += 1 }

            if let level = headingLevel(
                line, bodySize: bodySize, headingSizes: headingSizes,
                previousEmpty: position == 0 || lines[position - 1].text.isEmpty
                    || paragraph.isEmpty)
            {
                flush()
                // A heading wrapped over two lines with the same size.
                if let last = blocks.last, last.kind == .heading, last.level == level,
                    last.page == index, position > 0, lines[position - 1].text == lastLine(of: last)
                {
                    blocks[blocks.count - 1].text += " " + line.text
                    continue
                }
                blocks.append(
                    SourceBlock(
                        kind: .heading, level: level, text: line.text, page: index,
                        box: box(for: [line])))
                continue
            }

            if TextStructureParser.listItem(line.text) != nil, !paragraph.isEmpty {
                flush()
            }
            paragraph.append(line)

            // A short line that ends a sentence closes the paragraph.
            if let last = line.text.last, ".!?:;".contains(last),
                line.text.count < typicalLength * 7 / 10
            {
                flush()
            }
        }
        flush()

        let nonEmpty = lines.filter { !$0.text.isEmpty }.count
        let looksTabular = nonEmpty >= 6 && numericLines * 3 >= nonEmpty
        return (blocks, looksTabular)
    }

    private static func lastLine(of block: SourceBlock) -> String {
        block.text
    }

    private static func headingLevel(
        _ line: PDFLine, bodySize: Double, headingSizes: [Double], previousEmpty: Bool
    ) -> Int? {
        let text = line.text
        guard text.count >= 2, text.count <= 120 else { return nil }
        if let last = text.last, ".,;!?…".contains(last) { return nil }
        guard text.contains(where: \.isLetter) else { return nil }
        // Page numbers and running heads are removed by the cleaner; numbers
        // alone are never headings.
        if text.allSatisfy({ $0.isNumber || $0.isWhitespace }) { return nil }

        if line.fontSize > 0,
            let level = headingSizes.firstIndex(where: { abs($0 - line.fontSize) < 0.3 })
        {
            return level + 1
        }
        // Bold body-size lines are headings only when they stand alone.
        if line.isBold, previousEmpty, text.count <= 80, line.fontSize >= bodySize - 0.5 {
            return min(headingSizes.count + 1, 4)
        }
        if previousEmpty, let depth = TextStructureParser.numberedHeadingDepth(text),
            text.count <= 80, line.fontSize >= bodySize - 0.5, line.isBold || depth >= 2
        {
            return min(depth + headingSizes.count, 4)
        }
        return nil
    }

    private static func isNumericRow(_ text: String) -> Bool {
        let tokens = text.split(whereSeparator: \.isWhitespace)
        guard tokens.count >= 3 else { return false }
        let numeric = tokens.filter { token in
            token.contains(where: \.isNumber)
                && token.allSatisfy { $0.isNumber || ",.%−-+()$€₽".contains($0) }
        }
        return numeric.count * 2 >= tokens.count
    }

    private static func median(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }

    // MARK: - Outline

    private static func outlineEntries(_ document: PDFDocument) -> [OutlineEntry] {
        guard let root = document.outlineRoot else { return [] }
        var entries: [OutlineEntry] = []
        func walk(_ node: PDFOutline, level: Int) {
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                if let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !label.isEmpty, let page = child.destination?.page
                {
                    let pageIndex = document.index(for: page)
                    if pageIndex != NSNotFound {
                        entries.append(
                            OutlineEntry(title: label, level: min(level, 6), page: pageIndex))
                    }
                }
                if level < 4 { walk(child, level: level + 1) }
            }
        }
        walk(root, level: 1)
        return entries
    }
}

/// Decides whether a PDF text layer is real text or garbage from a scan, a
/// broken font encoding, or an image-only page.
nonisolated enum TextLayerQuality {
    static let acceptable = 0.55

    static func score(_ text: String) -> Double {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 24 else { return 0 }
        if trimmed.contains("(cid:") { return 0.1 }

        var letters = 0
        var digits = 0
        var latinSupplement = 0
        var replacement = 0
        var spaces = 0
        var total = 0
        for scalar in trimmed.unicodeScalars {
            total += 1
            switch scalar.value {
            case 0xFFFD, 0xE000...0xF8FF: replacement += 1
            case 0x00C0...0x00FF: latinSupplement += 1
            default: break
            }
            if CharacterSet.letters.contains(scalar) { letters += 1 }
            if CharacterSet.decimalDigits.contains(scalar) { digits += 1 }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { spaces += 1 }
        }
        guard total > 0 else { return 0 }
        let letterShare = Double(letters + digits) / Double(max(1, total - spaces))
        var score = min(1, letterShare / 0.85)
        // Cyrillic text in a broken encoding shows up as Latin-1 letters
        // ("Ïðèâåò"); a real French or German text has far fewer of them.
        let mojibake = Double(latinSupplement) / Double(max(1, letters))
        if mojibake > 0.3 { score *= 0.3 }
        score *= 1 - min(1, Double(replacement) / Double(total) * 10)
        // Words glued together: almost no spaces in a long text layer.
        let spaceShare = Double(spaces) / Double(total)
        if total > 200, spaceShare < 0.04 { score *= 0.4 }
        return max(0, min(1, score))
    }
}

/// Renders a PDF page to a bitmap. PDFKit applies rotation and the crop box,
/// so the image matches what the reader sees.
nonisolated enum PDFPageRenderer {
    /// Draws page `index` (0-based) of a CoreGraphics document upright, on
    /// white, at most `maxPixelSize` on the long side. Autoreleased drawing
    /// state is drained per page.
    static func image(document: CGPDFDocument, index: Int, maxPixelSize: Int) -> CGImage? {
        autoreleasepool {
            guard let page = document.page(at: index + 1) else { return nil }
            let box = page.getBoxRect(.cropBox)
            let quarterTurns = ((page.rotationAngle % 360) + 360) % 360 / 90
            let upright =
                quarterTurns % 2 == 1
                ? CGSize(width: box.height, height: box.width) : box.size
            let longest = max(upright.width, upright.height)
            guard longest > 0 else { return nil }
            let scale = min(4, CGFloat(maxPixelSize) / longest)
            let width = max(1, Int((upright.width * scale).rounded()))
            let height = max(1, Int((upright.height * scale).rounded()))
            guard
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            context.scaleBy(x: scale, y: scale)
            context.concatenate(
                page.getDrawingTransform(
                    .cropBox, rect: CGRect(origin: .zero, size: upright), rotate: 0,
                    preserveAspectRatio: true))
            context.drawPDFPage(page)
            return context.makeImage()
        }
    }

    static func image(page: PDFPage, maxPixelSize: Int) -> CGImage? {
        let bounds = page.bounds(for: .cropBox)
        let longest = max(bounds.width, bounds.height)
        guard longest > 0 else { return nil }
        let scale = min(4, CGFloat(maxPixelSize) / longest)
        let size = CGSize(
            width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        let thumbnail = page.thumbnail(of: size, for: .cropBox)
        #if os(iOS)
            return thumbnail.cgImage
        #elseif os(macOS)
            return thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }
}
