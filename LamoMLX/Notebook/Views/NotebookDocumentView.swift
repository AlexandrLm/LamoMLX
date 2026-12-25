import PDFKit
import SwiftUI

/// Where to open the document: at a citation (its areas highlighted) or at the
/// beginning of a section from the contents.
nonisolated struct NotebookDocumentFocus: Hashable, Sendable {
    var page: Int?
    var boxes: [PageBox] = []
    var chunkID: Int64?
    /// The sentence the answer relied on.
    var quote = ""
    var sectionOrdinal: Int?

    init(citation: NotebookCitation) {
        page = citation.page ?? citation.boxes.first?.page
        boxes = citation.boxes
        chunkID = citation.chunkID
        quote = citation.quote
    }

    init(section: SourceSection) {
        page = section.pageFrom
        sectionOrdinal = section.ordinal
    }
}

/// A source without pages as it was read: whole paragraphs and tables. The
/// passages of the index overlap and repeat table headers, so they are not
/// what a person wants to read.
nonisolated struct NotebookDocumentText: Sendable {
    private(set) var blocks: [SourceBlock] = []
    /// The cited blocks.
    private(set) var marked: Range<Int> = 0..<0
    /// Scroll to this block.
    private(set) var target: Int?
    private(set) var quote = ""

    init() {}

    /// From the beginning, or from the block where a section starts.
    init(blocks source: [SourceBlock], start: Int? = nil) {
        let origins = append(source)
        target = start.flatMap { start in origins.firstIndex { $0 >= start } }
    }

    /// At a citation. `chunk` is nil when the document was read again since
    /// that answer: the passages have other ids now, and the quote finds the
    /// place.
    init(blocks source: [SourceBlock], chunk: SourceChunk?, quote: String) {
        let origins = append(source)
        self.quote = quote
        if let chunk {
            let found = origins.indices.filter {
                (chunk.blockFrom..<max(chunk.blockFrom, chunk.blockTo)).contains(origins[$0])
            }
            if let row = found.first(where: { blocks[$0].text == chunk.text }) {
                marked = row..<(row + 1)
            } else if let first = found.first, let last = found.last {
                marked = first..<(last + 1)
            }
            target = marked.first { contains(quote, in: $0) } ?? marked.first
        } else if let index = blocks.indices.first(where: { contains(quote, in: $0) }) {
            marked = index..<(index + 1)
            target = index
        }
    }

    private func contains(_ quote: String, in index: Int) -> Bool {
        !quote.isEmpty && blocks[index].text.contains(quote)
    }

    /// A sheet of a workbook is one table of thousands of rows. It is shown in
    /// the same parts the index has, each under the header, so that only the
    /// visible ones are laid out. Returns the source block of every shown one.
    private mutating func append(_ source: [SourceBlock]) -> [Int] {
        var origins: [Int] = []
        for (index, block) in source.enumerated() {
            let parts = block.kind == .table ? Chunker.splitTable(block.text) : [block.text]
            for part in parts {
                var piece = block
                piece.text = part
                blocks.append(piece)
                origins.append(index)
            }
        }
        return origins
    }
}

/// A PDF opens in PDFKit with the citation highlighted; other sources open as
/// text with the place marked.
struct NotebookDocumentView: View {
    let notebooks: NotebookController
    let source: NotebookSource
    let focus: NotebookDocumentFocus?

    private enum Content {
        case pdf(PDFDocument)
        case text(NotebookDocumentText)
    }

    @State private var content: Content?

    var body: some View {
        Group {
            switch content {
            case .pdf(let document):
                NotebookPDFView(document: document, focus: focus)
                    .ignoresSafeArea(edges: .bottom)
            case .text(let text):
                NotebookTextDocumentView(text: text)
            case nil:
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LAMColor.background)
        .navigationTitle(source.title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: source.id) {
            if source.kind == .pdf, let url = notebooks.fileURL(for: source),
                let document = PDFDocument(url: url)
            {
                content = .pdf(document)
            } else {
                content = .text(await notebooks.text(of: source.id, focus: focus))
            }
        }
    }
}

// MARK: - Text

struct NotebookTextDocumentView: View {
    let text: NotebookDocumentText

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(text.blocks.enumerated()), id: \.offset) { index, block in
                        let isMarked = text.marked.contains(index)
                        NotebookBlockView(block: block, quote: isMarked ? text.quote : "")
                            .padding(isMarked ? 12 : 0)
                            .background(
                                RoundedRectangle(cornerRadius: LAMRadius.control)
                                    .fill(
                                        isMarked ? LAMColor.wash(LAMColor.signal, 0.14) : .clear))
                    }
                }
                .padding(LAMSpace.transcript)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .task {
                guard let target = text.target else { return }
                // The lazy rows have no heights before the first layout.
                try? await Task.sleep(for: .milliseconds(150))
                proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: 0.2))
            }
        }
    }
}

private struct NotebookBlockView: View {
    let block: SourceBlock
    let quote: String

    var body: some View {
        switch block.kind {
        case .table:
            FormattedText(text: block.text, compact: true, suppressesMiniApp: true)
        case .code, .formula:
            ScrollView(.horizontal) {
                Text(block.text)
                    .font(LAMFont.code)
                    .foregroundStyle(LAMColor.textPrimary)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .lamPanel()
        case .heading:
            Text(block.text)
                .font(block.level <= 1 ? LAMFont.title : LAMFont.heading)
                .foregroundStyle(LAMColor.textPrimary)
                .textSelection(.enabled)
                .padding(.top, 10)
                .accessibilityAddTraits(.isHeader)
        case .caption:
            paragraph
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.textSecondary)
        case .paragraph, .listItem:
            paragraph
                .font(LAMFont.body)
                .foregroundStyle(LAMColor.textPrimary)
        }
    }

    private var paragraph: some View {
        Text(NotebookCitationSheet.highlighted(block.text, quote: quote))
            .lineSpacing(4)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - PDF

#if os(iOS)
    typealias NotebookPlatformViewRepresentable = UIViewRepresentable
#else
    typealias NotebookPlatformViewRepresentable = NSViewRepresentable
#endif

struct NotebookPDFView: NotebookPlatformViewRepresentable {
    let document: PDFDocument
    let focus: NotebookDocumentFocus?

    private func makeView() -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = document
        Self.highlight(document: document, focus: focus)
        if let page = focus?.page, let pdfPage = document.page(at: page) {
            if let box = focus?.boxes.first(where: { $0.page == page }) {
                let rect = Self.pageRect(box.box, on: pdfPage)
                DispatchQueue.main.async {
                    view.go(to: rect.insetBy(dx: 0, dy: -40), on: pdfPage)
                }
            } else {
                view.go(to: pdfPage)
            }
        }
        return view
    }

    #if os(iOS)
        func makeUIView(context: Context) -> PDFView { makeView() }
        func updateUIView(_ view: PDFView, context: Context) {}
    #else
        func makeNSView(context: Context) -> PDFView { makeView() }
        func updateNSView(_ view: PDFView, context: Context) {}
    #endif

    /// Boxes are normalized with a top-left origin over the crop box; PDF
    /// space has a bottom-left origin.
    static func pageRect(_ box: BlockBox, on page: PDFPage) -> CGRect {
        let crop = page.bounds(for: .cropBox)
        return CGRect(
            x: crop.minX + box.x * crop.width,
            y: crop.maxY - (box.y + box.height) * crop.height,
            width: box.width * crop.width,
            height: box.height * crop.height)
    }

    /// Adds highlight annotations once per document instance; the document
    /// is created for this screen only, so the file is never modified.
    static func highlight(document: PDFDocument, focus: NotebookDocumentFocus?) {
        guard let focus else { return }
        for box in focus.boxes {
            guard let page = document.page(at: box.page) else { continue }
            let annotation = PDFAnnotation(
                bounds: pageRect(box.box, on: page).insetBy(dx: -2, dy: -2),
                forType: .highlight, withProperties: nil)
            #if os(iOS)
                annotation.color = UIColor(red: 0.78, green: 1, blue: 0, alpha: 0.35)
            #else
                annotation.color = NSColor(red: 0.78, green: 1, blue: 0, alpha: 0.35)
            #endif
            page.addAnnotation(annotation)
        }
    }
}
