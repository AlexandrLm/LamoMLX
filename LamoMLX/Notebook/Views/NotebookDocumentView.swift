import PDFKit
import SwiftUI

/// Where to open the document: at a citation (its areas highlighted) or at the
/// beginning of a section from the contents.
struct NotebookDocumentFocus: Hashable {
    var page: Int?
    var boxes: [PageBox] = []
    var chunkID: Int64?
    var sectionOrdinal: Int?

    init(citation: NotebookCitation) {
        page = citation.page ?? citation.boxes.first?.page
        boxes = citation.boxes
        chunkID = citation.chunkID
    }

    init(section: SourceSection) {
        page = section.pageFrom
        sectionOrdinal = section.ordinal
    }
}

/// A PDF opens in PDFKit with the citation highlighted; other sources open as
/// text, passage by passage, with the place marked.
struct NotebookDocumentView: View {
    let notebooks: NotebookController
    let source: NotebookSource
    let focus: NotebookDocumentFocus?

    var body: some View {
        Group {
            if source.kind == .pdf, let url = notebooks.fileURL(for: source),
                let document = PDFDocument(url: url)
            {
                NotebookPDFView(document: document, focus: focus)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                NotebookTextDocumentView(
                    chunks: notebooks.chunks(of: source.id), focus: focus)
            }
        }
        .navigationTitle(source.title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// MARK: - Text

struct NotebookTextDocumentView: View {
    let chunks: [RetrievedChunk]
    let focus: NotebookDocumentFocus?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(chunks) { chunk in
                        VStack(alignment: .leading, spacing: 6) {
                            if startsSection(chunk), !chunk.chunk.headingPath.isEmpty {
                                Text(chunk.chunk.headingPath)
                                    .font(LAMFont.label)
                                    .foregroundStyle(LAMColor.textSecondary)
                                    .padding(.top, 8)
                            }
                            Text(chunk.chunk.text)
                                .font(
                                    chunk.chunk.kind == .table
                                        ? LAMFont.code : LAMFont.body
                                )
                                .lineSpacing(4)
                                .foregroundStyle(LAMColor.textPrimary)
                                .textSelection(.enabled)
                                .padding(isFocused(chunk) ? 12 : 0)
                                .background(
                                    RoundedRectangle(cornerRadius: LAMRadius.control)
                                        .fill(
                                            isFocused(chunk)
                                                ? LAMColor.wash(LAMColor.signal, 0.25) : .clear))
                        }
                        .id(chunk.id)
                    }
                }
                .padding(LAMSpace.transcript)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(LAMColor.background)
            .task {
                guard let target = target else { return }
                try? await Task.sleep(for: .milliseconds(150))
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }

    private var target: Int64? {
        if let id = focus?.chunkID { return id }
        if let ordinal = focus?.sectionOrdinal {
            return chunks.first { $0.chunk.sectionOrdinal == ordinal }?.id
        }
        return nil
    }

    private func isFocused(_ chunk: RetrievedChunk) -> Bool {
        focus?.chunkID == chunk.id
    }

    private func startsSection(_ chunk: RetrievedChunk) -> Bool {
        guard let index = chunks.firstIndex(where: { $0.id == chunk.id }) else { return false }
        return index == 0 || chunks[index - 1].chunk.sectionOrdinal != chunk.chunk.sectionOrdinal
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
