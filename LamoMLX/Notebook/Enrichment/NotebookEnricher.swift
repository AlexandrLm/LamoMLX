import Foundation

/// Writes section summaries, then a source guide (summary, topics, suggested
/// questions) with the loaded chat model. Runs in the background; every
/// utility completion yields to a user turn, and progress is stored per
/// section so an interrupted guide continues where it stopped.
actor NotebookEnricher {
    private let database: NotebookDatabase
    private var queue: [UUID] = []
    private var worker: Task<Void, Never>?
    private var engine: (any InferenceEngineProtocol)?
    private var modelID: String?
    private var language: [UUID: String] = [:]
    private var handler: (@Sendable (UUID) -> Void)?

    /// Text sent per summary.
    static let sectionInputTokens = 1_800
    /// A document without headings is one long section. It is read in this
    /// many places, spread evenly, instead of only at its start.
    static let maxSectionParts = 4
    /// Sections shorter than this are summarized by their own text.
    static let minimumSectionTokens = 60

    init(database: NotebookDatabase) {
        self.database = database
    }

    func setHandler(_ handler: @escaping @Sendable (UUID) -> Void) {
        self.handler = handler
    }

    /// The model that writes summaries. `nil` pauses enrichment.
    func setEngine(_ engine: (any InferenceEngineProtocol)?, modelID: String?) {
        self.engine = engine
        self.modelID = modelID
        if engine != nil { startIfNeeded() }
    }

    func enqueue(_ sourceID: UUID) {
        guard !queue.contains(sourceID) else { return }
        queue.append(sourceID)
        startIfNeeded()
    }

    func cancel(_ sourceID: UUID) {
        queue.removeAll { $0 == sourceID }
    }

    func cancelAll() {
        queue.removeAll()
        worker?.cancel()
        worker = nil
    }

    var pending: [UUID] { queue }

    private func startIfNeeded() {
        guard worker == nil, engine != nil, !queue.isEmpty else { return }
        worker = Task { [weak self] in
            await self?.drain()
        }
    }

    private func drain() async {
        while let id = queue.first, let engine, let modelID {
            if Task.isCancelled { break }
            let finished = await enrich(id, engine: engine, modelID: modelID)
            if finished {
                queue.removeAll { $0 == id }
                handler?(id)
            } else {
                // Interrupted by a user turn or a model change: try later.
                break
            }
        }
        worker = nil
    }

    /// Returns false when interrupted, so the source stays queued.
    private func enrich(
        _ id: UUID, engine: any InferenceEngineProtocol, modelID: String
    ) async -> Bool {
        guard let source = database.attempt({ try $0.fetchSource(id) }), source.status == .ready,
            let sections = database.attempt({ try $0.fetchSections(sourceID: id) }),
            let blocks = database.attempt({ try $0.fetchBlocks(sourceID: id) })
        else { return true }

        var summaries: [(title: String, summary: String)] = []
        for section in sections {
            if Task.isCancelled { return false }
            let text = Self.sectionText(section, blocks: blocks)
            let tokens = NotebookTokens.estimate(text)
            guard tokens > 0 else { continue }
            if let existing = section.summary, !existing.isEmpty {
                summaries.append((section.title, existing))
                continue
            }
            let summary: String
            if tokens < Self.minimumSectionTokens {
                summary = text
            } else {
                let path = StructureBuilder.headingPath(for: section, in: sections)
                var parts: [String] = []
                do {
                    for part in Self.parts(of: text) {
                        let prompt = NotebookPromptBuilder.sectionSummaryPrompt(
                            title: source.title, path: path, text: part, language: source.language)
                        parts.append(
                            Self.clean(
                                try await engine.complete(
                                    UtilityRequest(
                                        prompt: prompt, maxTokens: 220, contextTokens: 4_096))))
                    }
                } catch {
                    return false
                }
                summary = parts.filter { !$0.isEmpty }.joined(separator: " ")
            }
            let cleaned = Self.clean(summary)
            guard !cleaned.isEmpty else { continue }
            database.attempt { try $0.updateSectionSummary(
                sourceID: id, ordinal: section.ordinal, summary: cleaned, modelID: modelID) }
            summaries.append((section.title, cleaned))
        }

        guard !summaries.isEmpty else { return true }
        // Every section gets the same share, or the guide of a long document
        // would tell only about its beginning.
        let share = max(40, 3_000 / summaries.count)
        let digest = Self.truncate(
            summaries.map { Self.truncate("\($0.title): \($0.summary)", tokens: share) }
                .joined(separator: "\n"),
            tokens: 3_000)
        let prompt = NotebookPromptBuilder.sourceGuidePrompt(
            title: source.title, summaries: digest, language: source.language)
        do {
            let output = try await engine.complete(
                UtilityRequest(prompt: prompt, maxTokens: 400, contextTokens: 6_144))
            let guide = Self.parseGuide(output)
            database.attempt { try $0.updateSourceGuide(
                sourceID: id, summary: guide.summary.isEmpty ? summaries[0].summary : guide.summary,
                topics: guide.topics, questions: guide.questions, modelID: modelID) }
        } catch {
            return false
        }
        return true
    }

    // MARK: - Helpers

    static func sectionText(_ section: SourceSection, blocks: [SourceBlock]) -> String {
        let lower = max(0, section.blockFrom)
        let upper = min(blocks.count, section.blockTo)
        guard lower < upper else { return "" }
        return blocks[lower..<upper]
            .filter { !($0.kind == .heading && $0.text == section.title) }
            .map(\.text)
            .joined(separator: "\n\n")
    }

    /// Pieces of a long text to summarize: whole when it fits, otherwise up to
    /// `maxSectionParts` windows from the start to the end.
    static func parts(of text: String) -> [String] {
        let size = sectionInputTokens * 3 * 100 / 115
        guard text.count > size else { return [text] }
        let count = min(maxSectionParts, (text.count + size - 1) / size)
        let step = Double(text.count - size) / Double(count - 1)
        return (0..<count).map { index in
            let start = text.index(text.startIndex, offsetBy: Int(Double(index) * step))
            let end = text.index(start, offsetBy: size, limitedBy: text.endIndex) ?? text.endIndex
            return String(text[start..<end])
        }
    }

    static func truncate(_ text: String, tokens: Int) -> String {
        let characters = tokens * 3 * 100 / 115
        guard text.count > characters else { return text }
        return String(text.prefix(characters)) + "…"
    }

    static func clean(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Summary:", "Резюме:", "Краткое содержание:", "Конспект:"]
        where value.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return CitationParser.strippingMarkers(value)
    }

    struct Guide: Equatable {
        var summary: String
        var topics: [String]
        var questions: [String]
    }

    /// Reads the SUMMARY/TOPICS/QUESTIONS reply. Small models drift from the
    /// format, so missing fields are tolerated and stray list markers removed.
    static func parseGuide(_ text: String) -> Guide {
        var summary = ""
        var topics: [String] = []
        var questions: [String] = []
        var current: String?
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let upper = line.uppercased()
            if upper.hasPrefix("SUMMARY:") {
                current = "summary"
                summary = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            } else if upper.hasPrefix("TOPICS:") {
                current = "topics"
                topics += split(String(line.dropFirst(7)), separators: ";,")
            } else if upper.hasPrefix("QUESTIONS:") {
                current = "questions"
                questions += split(String(line.dropFirst(10)), separators: "|")
            } else if current == "summary" {
                summary += (summary.isEmpty ? "" : " ") + line
            } else if current == "topics" {
                topics += split(line, separators: ";,")
            } else if current == "questions" {
                questions += split(line, separators: "|")
            }
        }
        return Guide(
            summary: summary.trimmingCharacters(in: .whitespaces),
            topics: Array(topics.prefix(7)),
            questions: Array(questions.filter { $0.count > 6 }.prefix(5)))
    }

    private static func split(_ text: String, separators: String) -> [String] {
        text.split(whereSeparator: { separators.contains($0) })
            .map {
                $0.trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(
                        of: #"^(?:[-•*]|\d{1,2}[.)])\s*"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }
}
