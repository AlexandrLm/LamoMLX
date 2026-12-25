import CoreGraphics
import Foundation

/// A notebook: a set of sources and one grounded conversation about them.
nonisolated struct Notebook: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    /// Answers may use general knowledge beyond the sources. Off by default:
    /// a notebook answers from the sources or says the answer is not there.
    var allowsGeneralKnowledge: Bool

    init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        allowsGeneralKnowledge: Bool = false
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.allowsGeneralKnowledge = allowsGeneralKnowledge
    }
}

// MARK: - Sources

nonisolated enum SourceKind: String, Codable, Sendable, CaseIterable {
    case pdf
    case markdown
    case text
    case web
    case image
    case note
}

/// What a person calls the document. Tables, slides and books are all text to
/// the pipeline.
nonisolated enum SourceFormat: Sendable {
    case pdf
    case document
    case table
    case slides
    case book
    case web
    case photo
    case note
    case text
}

/// Where a source is in the ingestion pipeline. Stored, so a relaunch shows
/// the same state and resumes the job.
nonisolated enum SourceStatus: String, Codable, Sendable {
    case queued
    case extracting
    case recognizing
    case indexing
    case ready
    case failed

    var isProcessing: Bool {
        switch self {
        case .queued, .extracting, .recognizing, .indexing: true
        case .ready, .failed: false
        }
    }
}

nonisolated struct NotebookSource: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let notebookID: UUID
    var kind: SourceKind
    var title: String
    /// The user typed the title; the pipeline leaves it alone.
    var hasOwnTitle: Bool
    /// File name inside the notebook's `sources/` folder, when there is one.
    var fileName: String?
    /// Original address of a web source.
    var url: String?
    var sha256: String
    var status: SourceStatus
    /// 0...1 within the current status.
    var progress: Double
    var pipelineVersion: Int
    /// BCP-47 code from `NLLanguageRecognizer`, e.g. "ru" or "en".
    var language: String?
    var pageCount: Int
    var tokenCount: Int
    var summary: String?
    var summaryModelID: String?
    var topics: [String]
    var questions: [String]
    var error: String?
    /// Included in retrieval. The source panel toggles it.
    var isSelected: Bool
    /// Which recognizer reads scanned pages; kept across reprocessing.
    var ocrMode: OCRMode
    var createdAt: Date

    init(
        id: UUID = UUID(),
        notebookID: UUID,
        kind: SourceKind,
        title: String,
        hasOwnTitle: Bool = false,
        fileName: String? = nil,
        url: String? = nil,
        sha256: String,
        status: SourceStatus = .queued,
        progress: Double = 0,
        pipelineVersion: Int = NotebookPipeline.version,
        language: String? = nil,
        pageCount: Int = 0,
        tokenCount: Int = 0,
        summary: String? = nil,
        summaryModelID: String? = nil,
        topics: [String] = [],
        questions: [String] = [],
        error: String? = nil,
        isSelected: Bool = true,
        ocrMode: OCRMode = .system,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.notebookID = notebookID
        self.kind = kind
        self.title = title
        self.hasOwnTitle = hasOwnTitle
        self.fileName = fileName
        self.url = url
        self.sha256 = sha256
        self.status = status
        self.progress = progress
        self.pipelineVersion = pipelineVersion
        self.language = language
        self.pageCount = pageCount
        self.tokenCount = tokenCount
        self.summary = summary
        self.summaryModelID = summaryModelID
        self.topics = topics
        self.questions = questions
        self.error = error
        self.isSelected = isSelected
        self.ocrMode = ocrMode
        self.createdAt = createdAt
    }
}

/// Recognizer for pages without a text layer.
nonisolated enum OCRMode: String, Codable, Sendable {
    /// Vision `RecognizeDocumentsRequest`: fast, on every device, keeps line boxes.
    case system
    /// OvisOCR3 on MLX: slower, better tables, formulas and complex layouts.
    case model
}

/// Bumped when extraction, cleaning or chunking changes. A source indexed by
/// an older pipeline is processed again lazily.
nonisolated enum NotebookPipeline {
    static let version = 2
}

// MARK: - Document model

/// How the text of a page was obtained.
nonisolated enum PageOrigin: String, Codable, Sendable {
    case textLayer
    case vision
    case ocrModel
    case plain
}

nonisolated struct SourcePage: Hashable, Codable, Sendable {
    var index: Int
    var width: Double
    var height: Double
    var origin: PageOrigin
    /// 0...1: how much the extracted text can be trusted.
    var quality: Double
    /// The page has a table, chart or figure that a vision model should see.
    var hasVisualContent: Bool
}

nonisolated enum BlockKind: String, Codable, Sendable {
    case heading
    case paragraph
    case listItem
    case table
    case caption
    case code
    case formula
}

/// Normalized rectangle in page space: origin top-left, 0...1 on both axes.
nonisolated struct BlockBox: Hashable, Codable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    func union(_ other: BlockBox) -> BlockBox {
        let r = rect.union(other.rect)
        return BlockBox(
            x: r.minX, y: r.minY, width: r.width, height: r.height)
    }
}

/// One structural unit of a source: a heading, a paragraph, a table.
nonisolated struct SourceBlock: Hashable, Codable, Sendable {
    var kind: BlockKind
    /// Heading level 1...6; 0 for other blocks.
    var level: Int
    var text: String
    /// 0-based page, nil for sources without pages.
    var page: Int?
    var box: BlockBox?
    var confidence: Double

    init(
        kind: BlockKind,
        level: Int = 0,
        text: String,
        page: Int? = nil,
        box: BlockBox? = nil,
        confidence: Double = 1
    ) {
        self.kind = kind
        self.level = level
        self.text = text
        self.page = page
        self.box = box
        self.confidence = confidence
    }
}

/// The extractor's output: pages and blocks in reading order, plus an outline
/// when the file has one.
nonisolated struct ExtractedDocument: Sendable {
    var title: String
    var pages: [SourcePage]
    var blocks: [SourceBlock]
    /// Outline entries from the file itself (PDF bookmarks).
    var outline: [OutlineEntry]

    init(
        title: String,
        pages: [SourcePage] = [],
        blocks: [SourceBlock],
        outline: [OutlineEntry] = []
    ) {
        self.title = title
        self.pages = pages
        self.blocks = blocks
        self.outline = outline
    }
}

nonisolated struct OutlineEntry: Hashable, Sendable {
    var title: String
    var level: Int
    var page: Int
}

nonisolated extension NotebookSource {
    /// Its passages are in the index, so it takes part in answers. That is
    /// before the vectors are ready, and also while a document is read again:
    /// the old text stays until the new one replaces it.
    var isSearchable: Bool { tokenCount > 0 && status != .failed }

    var format: SourceFormat {
        switch kind {
        case .pdf: return .pdf
        case .web: return .web
        case .image: return .photo
        case .note: return .note
        case .markdown, .text: break
        }
        switch fileName.map({ ($0 as NSString).pathExtension.lowercased() }) ?? "" {
        case "csv", "tsv", "xlsx", "xlsm": return .table
        case "pptx", "pptm", "ppsx": return .slides
        case "epub": return .book
        case "docx", "docm", "dotx", "doc", "odt", "rtf": return .document
        default: return .text
        }
    }
}

// MARK: - Structure and chunks

nonisolated struct SourceSection: Hashable, Codable, Sendable {
    /// Index within the source, stable for one pipeline version.
    var ordinal: Int
    var parentOrdinal: Int?
    var title: String
    var level: Int
    var pageFrom: Int?
    var pageTo: Int?
    /// Range in the source's block list.
    var blockFrom: Int
    var blockTo: Int
    var summary: String?
    var summaryModelID: String?
}

nonisolated enum ChunkKind: String, Codable, Sendable {
    case text
    case table
}

/// A retrievable passage. Never crosses a section boundary.
nonisolated struct SourceChunk: Hashable, Codable, Sendable {
    var ordinal: Int
    var sectionOrdinal: Int
    var kind: ChunkKind
    /// What the model reads.
    var text: String
    /// "Источник › Глава › Раздел"; used in the passage label and the
    /// embedding title.
    var headingPath: String
    var pageFrom: Int?
    var pageTo: Int?
    var blockFrom: Int
    var blockTo: Int
    var tokens: Int
    /// Union of the block boxes per page, for highlighting.
    var boxes: [PageBox]
}

nonisolated struct PageBox: Hashable, Codable, Sendable {
    var page: Int
    var box: BlockBox
}

/// A chunk as retrieval returns it, with its source and stored id.
nonisolated struct RetrievedChunk: Identifiable, Hashable, Sendable {
    let id: Int64
    let sourceID: UUID
    let sourceTitle: String
    let sourceKind: SourceKind
    var chunk: SourceChunk
    /// Final relevance in 0...1 after fusion and reranking.
    var score: Double
    /// Share of informative query stems that occur in the chunk.
    var coverage: Double

    var label: String {
        var parts = [sourceTitle]
        if let page = chunk.pageFrom {
            if let to = chunk.pageTo, to != page {
                parts.append(String(localized: "стр. \(page + 1)–\(to + 1)"))
            } else {
                parts.append(String(localized: "стр. \(page + 1)"))
            }
        }
        let path = chunk.headingPath.droppingTitle(sourceTitle)
        if !path.isEmpty { parts.append(path) }
        return parts.joined(separator: " · ")
    }
}

nonisolated extension String {
    /// A heading path without the document's title in front: the first heading
    /// of a document is often the title, and it is shown next to the path.
    func droppingTitle(_ title: String) -> String {
        if self == title { return "" }
        let repeated = title + " › "
        return hasPrefix(repeated) ? String(dropFirst(repeated.count)) : self
    }
}

// MARK: - Conversation

/// A verified reference from an answer to a passage.
nonisolated struct NotebookCitation: Hashable, Codable, Sendable, Identifiable {
    var number: Int
    var chunkID: Int64
    var sourceID: UUID
    var sourceTitle: String
    var page: Int?
    var headingPath: String
    /// The passage text shown in the citation sheet.
    var passage: String
    /// The span inside `passage` that supports the sentence, for highlight.
    var quote: String
    var boxes: [PageBox]
    /// Support of the claim by the passage, 0...1.
    var support: Double

    var id: Int { number }
}

/// One sentence of an answer linked to its citations.
nonisolated struct CitedSentence: Hashable, Codable, Sendable {
    var range: Range<Int>
    var citationNumbers: [Int]
    var isSupported: Bool
}

nonisolated enum NotebookAnswerMode: String, Codable, Sendable {
    case full
    case retrieval
    case global
    case navigation
    case notFound
}

nonisolated struct NotebookMessage: Identifiable, Hashable, Codable, Sendable {
    nonisolated enum Role: String, Codable, Sendable {
        case user
        case assistant
    }

    let id: UUID
    let notebookID: UUID
    var role: Role
    var text: String
    var reasoning: String
    var citations: [NotebookCitation]
    var mode: NotebookAnswerMode?
    /// Passages shown under a weak answer ("Что нашлось в источниках").
    var fallbackPassages: [NotebookCitation]
    var modelID: String?
    var tokensPerSecond: Double?
    var errorMessage: String?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        notebookID: UUID,
        role: Role,
        text: String,
        reasoning: String = "",
        citations: [NotebookCitation] = [],
        mode: NotebookAnswerMode? = nil,
        fallbackPassages: [NotebookCitation] = [],
        modelID: String? = nil,
        tokensPerSecond: Double? = nil,
        errorMessage: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.notebookID = notebookID
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.citations = citations
        self.mode = mode
        self.fallbackPassages = fallbackPassages
        self.modelID = modelID
        self.tokensPerSecond = tokensPerSecond
        self.errorMessage = errorMessage
        self.createdAt = createdAt
    }
}

nonisolated struct NotebookNote: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let notebookID: UUID
    var title: String
    var body: String
    var citations: [NotebookCitation]
    var createdAt: Date

    init(
        id: UUID = UUID(),
        notebookID: UUID,
        title: String,
        body: String,
        citations: [NotebookCitation] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.notebookID = notebookID
        self.title = title
        self.body = body
        self.citations = citations
        self.createdAt = createdAt
    }
}
