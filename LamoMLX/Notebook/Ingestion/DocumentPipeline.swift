import Foundation
import NaturalLanguage

// MARK: - Cleaning

/// Removes what is not content: running heads and footers, page numbers,
/// ligatures, soft hyphens and duplicated blocks.
nonisolated enum TextCleaner {
    static func clean(_ document: ExtractedDocument) -> ExtractedDocument {
        var document = document
        document.blocks = document.blocks.compactMap { block in
            var block = block
            block.text = normalize(block.text, keepNewlines: block.kind == .code || block.kind == .table)
            return block.text.isEmpty ? nil : block
        }
        document.blocks = removeRunningElements(document.blocks, pageCount: document.pages.count)
        document.blocks = removeConsecutiveDuplicates(document.blocks)
        return document
    }

    static func normalize(_ text: String, keepNewlines: Bool) -> String {
        var result = text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "\u{00AD}", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
        if keepNewlines {
            result = result.split(separator: "\n", omittingEmptySubsequences: false)
                .map { line in
                    line.replacingOccurrences(
                        of: #"[ \t]+$"#, with: "", options: .regularExpression)
                }
                .joined(separator: "\n")
        } else {
            result = result.replacingOccurrences(
                of: #"\s+"#, with: " ", options: .regularExpression)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A block near the top or bottom edge whose text, with digits masked,
    /// repeats on at least a third of the pages is a running head, a footer
    /// or a page number. Bare page numbers are removed anywhere near an edge.
    static func removeRunningElements(_ blocks: [SourceBlock], pageCount: Int) -> [SourceBlock] {
        guard pageCount >= 3 else { return blocks }
        func isEdge(_ block: SourceBlock) -> Bool {
            guard let box = block.box else { return false }
            return box.y < 0.09 || box.y + box.height > 0.91
        }
        var pagesByKey: [String: Set<Int>] = [:]
        for block in blocks where block.text.count <= 140 {
            guard let page = block.page, isEdge(block) || block.box == nil else { continue }
            pagesByKey[mask(block.text), default: []].insert(page)
        }
        let threshold = max(3, pageCount / 3)
        let repeated = Set(pagesByKey.filter { $0.value.count >= threshold }.keys)

        return blocks.filter { block in
            if block.page != nil, isEdge(block) || block.box == nil,
                block.text.count <= 140, repeated.contains(mask(block.text))
            {
                return false
            }
            if isEdge(block), isPageNumber(block.text) { return false }
            return true
        }
    }

    static func mask(_ text: String) -> String {
        String(text.lowercased().map { $0.isNumber ? "#" : $0 })
            .replacingOccurrences(of: #"#+"#, with: "#", options: .regularExpression)
    }

    /// "12", "- 12 -", "стр. 12", "Page 12 of 300", "12 / 300".
    static func isPageNumber(_ text: String) -> Bool {
        let pattern =
            #"^(?i)(стр\.?|страница|page|p\.)?\s*[-–—]?\s*\d{1,4}\s*[-–—]?\s*((из|of|/)\s*\d{1,4})?$"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func removeConsecutiveDuplicates(_ blocks: [SourceBlock]) -> [SourceBlock] {
        var result: [SourceBlock] = []
        for block in blocks {
            if let last = result.last, last.text == block.text, last.kind == block.kind {
                continue
            }
            result.append(block)
        }
        return result
    }
}

// MARK: - Structure

/// Builds sections from headings. A section is the run of blocks between two
/// headings of any level; its heading path names all enclosing headings, so
/// chunks never cross a boundary and still know where they are.
nonisolated enum StructureBuilder {
    /// Sections without headings are cut at roughly this many tokens.
    static let syntheticSectionTokens = 1_500

    struct Result: Sendable {
        var blocks: [SourceBlock]
        var sections: [SourceSection]
    }

    static func build(_ document: ExtractedDocument) -> Result {
        var blocks = applyOutline(document.outline, to: document.blocks)
        blocks = normalizeHeadingLevels(blocks)

        guard blocks.contains(where: { $0.kind == .heading }) else {
            return Result(blocks: blocks, sections: syntheticSections(blocks, title: document.title))
        }

        var sections: [SourceSection] = []
        // Open sections by level, for parents and the heading path.
        var stack: [(level: Int, ordinal: Int)] = []

        let firstHeading = blocks.firstIndex(where: { $0.kind == .heading }) ?? 0
        if firstHeading > 0 {
            sections.append(
                SourceSection(
                    ordinal: 0, parentOrdinal: nil, title: document.title, level: 0,
                    pageFrom: blocks[0].page, pageTo: blocks[firstHeading - 1].page,
                    blockFrom: 0, blockTo: firstHeading))
        }

        var index = firstHeading
        while index < blocks.count {
            let heading = blocks[index]
            var end = index + 1
            while end < blocks.count, blocks[end].kind != .heading { end += 1 }

            while let top = stack.last, top.level >= heading.level { stack.removeLast() }
            let ordinal = sections.count
            sections.append(
                SourceSection(
                    ordinal: ordinal, parentOrdinal: stack.last?.ordinal,
                    title: heading.text, level: heading.level,
                    pageFrom: heading.page, pageTo: blocks[end - 1].page ?? heading.page,
                    blockFrom: index, blockTo: end))
            stack.append((heading.level, ordinal))
            index = end
        }
        return Result(blocks: blocks, sections: sections)
    }

    /// "Источник › Глава 2 › Методика" without the source title.
    static func headingPath(for section: SourceSection, in sections: [SourceSection]) -> String {
        var titles: [String] = []
        var current: SourceSection? = section
        var guardCount = 0
        while let value = current, guardCount < 8 {
            if value.level > 0 { titles.append(value.title) }
            current = value.parentOrdinal.flatMap { parent in
                sections.first { $0.ordinal == parent }
            }
            guardCount += 1
        }
        return titles.reversed().map { shorten($0, limit: 80) }.joined(separator: " › ")
    }

    /// The PDF outline is the most reliable structure. Its entries become
    /// headings on their pages: an existing block with the same text is
    /// promoted, otherwise a heading is inserted before the page's first block.
    private static func applyOutline(
        _ outline: [OutlineEntry], to blocks: [SourceBlock]
    ) -> [SourceBlock] {
        guard outline.count >= 2 else { return blocks }
        var blocks = blocks
        let outlineDepth = outline.map(\.level).max() ?? 1

        // Font-based headings become deeper than any outline level.
        for index in blocks.indices where blocks[index].kind == .heading {
            blocks[index].level = min(6, outlineDepth + blocks[index].level)
        }

        for entry in outline.reversed() {
            let key = matchKey(entry.title)
            if let match = blocks.firstIndex(where: {
                $0.page == entry.page && $0.text.count <= 200
                    && (matchKey($0.text) == key
                        || (key.count >= 6 && matchKey($0.text).hasPrefix(key)))
            }) {
                blocks[match].kind = .heading
                blocks[match].level = entry.level
            } else if let first = blocks.firstIndex(where: { ($0.page ?? -1) >= entry.page }) {
                blocks.insert(
                    SourceBlock(
                        kind: .heading, level: entry.level, text: entry.title,
                        page: entry.page),
                    at: first)
            }
        }
        return blocks
    }

    /// Levels can skip ("#" then "###"); compress them to consecutive levels
    /// so parents are found correctly.
    private static func normalizeHeadingLevels(_ blocks: [SourceBlock]) -> [SourceBlock] {
        let used = Set(blocks.filter { $0.kind == .heading }.map(\.level)).sorted()
        guard !used.isEmpty else { return blocks }
        var mapping: [Int: Int] = [:]
        for (position, level) in used.enumerated() { mapping[level] = position + 1 }
        return blocks.map { block in
            guard block.kind == .heading else { return block }
            var copy = block
            copy.level = mapping[block.level] ?? block.level
            return copy
        }
    }

    private static func syntheticSections(_ blocks: [SourceBlock], title: String) -> [SourceSection] {
        guard !blocks.isEmpty else { return [] }
        var sections: [SourceSection] = []
        var start = 0
        var tokens = 0
        for index in blocks.indices {
            tokens += NotebookTokens.estimate(blocks[index].text)
            let pageChanges =
                index + 1 < blocks.count && blocks[index + 1].page != blocks[index].page
            let isLast = index == blocks.count - 1
            if isLast || (tokens >= syntheticSectionTokens && (pageChanges || tokens >= syntheticSectionTokens * 2)) {
                let pageFrom = blocks[start].page
                let pageTo = blocks[index].page
                let label: String
                if let from = pageFrom, let to = pageTo {
                    label = from == to
                        ? String(localized: "Стр. \(from + 1)")
                        : String(localized: "Стр. \(from + 1)–\(to + 1)")
                } else {
                    label = sections.isEmpty && isLast
                        ? title : String(localized: "Часть \(sections.count + 1)")
                }
                sections.append(
                    SourceSection(
                        ordinal: sections.count, parentOrdinal: nil, title: label, level: 0,
                        pageFrom: pageFrom, pageTo: pageTo, blockFrom: start, blockTo: index + 1))
                start = index + 1
                tokens = 0
            }
        }
        return sections
    }

    private static func matchKey(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func shorten(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }
}

// MARK: - Chunking

/// Cuts sections into passages of 250–400 tokens. A chunk never crosses a
/// section, a table is its own chunk, a list stays with its lead-in line, and
/// a long paragraph is split on sentences with one sentence of overlap.
nonisolated enum Chunker {
    static let targetTokens = 320
    static let maxTokens = 420
    static let minTokens = 80

    static func chunk(blocks: [SourceBlock], sections: [SourceSection]) -> [SourceChunk] {
        var chunks: [SourceChunk] = []

        for section in sections {
            let path = StructureBuilder.headingPath(for: section, in: sections)
            var pending: [(index: Int, text: String)] = []
            var pendingTokens = 0

            func emit(kind: ChunkKind = .text) {
                guard !pending.isEmpty else { return }
                let text = pending.map(\.text).joined(separator: "\n\n")
                let indices = pending.map(\.index)
                let tokens = NotebookTokens.estimate(text)
                // A short tail joins the previous chunk of the same section.
                if kind == .text, tokens < minTokens, let last = chunks.last,
                    last.sectionOrdinal == section.ordinal, last.kind == .text,
                    last.tokens + tokens <= maxTokens
                {
                    var merged = last
                    merged.text += "\n\n" + text
                    merged.tokens += tokens
                    merged.blockTo = max(merged.blockTo, (indices.max() ?? 0) + 1)
                    merged.pageTo = pageTo(indices, blocks: blocks) ?? merged.pageTo
                    merged.boxes = mergeBoxes(merged.boxes, boxes(for: indices, blocks: blocks))
                    chunks[chunks.count - 1] = merged
                } else {
                    chunks.append(
                        SourceChunk(
                            ordinal: chunks.count, sectionOrdinal: section.ordinal, kind: kind,
                            text: text, headingPath: path,
                            pageFrom: pageFrom(indices, blocks: blocks),
                            pageTo: pageTo(indices, blocks: blocks),
                            blockFrom: indices.min() ?? section.blockFrom,
                            blockTo: (indices.max() ?? section.blockFrom) + 1,
                            tokens: tokens, boxes: boxes(for: indices, blocks: blocks)))
                }
                pending.removeAll()
                pendingTokens = 0
            }

            for index in section.blockFrom..<section.blockTo {
                let block = blocks[index]
                if block.kind == .heading, index == section.blockFrom { continue }
                let tokens = NotebookTokens.estimate(block.text)

                if block.kind == .table {
                    emit()
                    for part in splitTable(block.text) {
                        pending = [(index, part)]
                        pendingTokens = NotebookTokens.estimate(part)
                        emit(kind: .table)
                    }
                    continue
                }

                if tokens > maxTokens {
                    emit()
                    let parts =
                        block.kind == .code ? splitLines(block.text) : splitLong(block.text)
                    for part in parts {
                        pending = [(index, part)]
                        pendingTokens = NotebookTokens.estimate(part)
                        emit()
                    }
                    continue
                }

                let leadIn = pending.last?.text.hasSuffix(":") == true
                let continuesList = block.kind == .listItem
                    && pending.last.map { blocks[$0.index].kind == .listItem } == true
                if pendingTokens + tokens > targetTokens, !pending.isEmpty {
                    let canStretch = (leadIn || continuesList) && pendingTokens + tokens <= maxTokens
                    if !canStretch { emit() }
                }
                pending.append((index, block.text))
                pendingTokens += tokens
            }
            emit()
        }
        for index in chunks.indices { chunks[index].ordinal = index }
        return chunks
    }

    /// Splits on sentence boundaries; each part starts with the last sentence
    /// of the previous one so a claim split across parts is still findable.
    static func splitLong(_ text: String) -> [String] {
        let sentences = NotebookText.sentences(text)
        guard sentences.count > 1 else { return hardSplit(text) }
        var parts: [String] = []
        var current: [String] = []
        var tokens = 0
        for sentence in sentences {
            let size = NotebookTokens.estimate(sentence)
            if tokens + size > targetTokens, !current.isEmpty {
                parts.append(current.joined(separator: " "))
                let overlap = current.last.map { [$0] } ?? []
                current = overlap
                tokens = overlap.reduce(0) { $0 + NotebookTokens.estimate($1) }
            }
            if size > maxTokens {
                parts.append(contentsOf: hardSplit(sentence))
                current = []
                tokens = 0
                continue
            }
            current.append(sentence)
            tokens += size
        }
        if !current.isEmpty {
            let tail = current.joined(separator: " ")
            if let last = parts.last, NotebookTokens.estimate(tail) < minTokens,
                NotebookTokens.estimate(last + " " + tail) <= maxTokens + minTokens
            {
                parts[parts.count - 1] = last + " " + tail
            } else {
                parts.append(tail)
            }
        }
        return parts
    }

    /// Code is cut between lines: joined into sentences it would lose the line
    /// breaks and the indentation.
    static func splitLines(_ text: String) -> [String] {
        var parts: [String] = []
        var current: [String] = []
        var tokens = 0
        for line in text.components(separatedBy: "\n") {
            let size = NotebookTokens.estimate(line)
            if tokens + size > targetTokens, !current.isEmpty {
                parts.append(current.joined(separator: "\n"))
                current = []
                tokens = 0
            }
            if size > maxTokens {
                parts.append(contentsOf: hardSplit(line))
            } else {
                current.append(line)
                tokens += size
            }
        }
        if !current.isEmpty { parts.append(current.joined(separator: "\n")) }
        return parts.filter { !$0.allSatisfy(\.isWhitespace) }
    }

    private static func hardSplit(_ text: String) -> [String] {
        let words = text.split(separator: " ")
        var parts: [String] = []
        var current: [Substring] = []
        var characters = 0
        let limit = targetTokens * 3
        for word in words {
            if characters + word.count > limit, !current.isEmpty {
                parts.append(current.joined(separator: " "))
                current = []
                characters = 0
            }
            current.append(word)
            characters += word.count + 1
        }
        if !current.isEmpty { parts.append(current.joined(separator: " ")) }
        return parts
    }

    /// A long table is cut by rows; every part repeats the header row.
    static func splitTable(_ text: String) -> [String] {
        guard NotebookTokens.estimate(text) > maxTokens else { return [text] }
        let rows = text.components(separatedBy: "\n")
        guard rows.count > 3 else { return [text] }
        let hasDivider = rows.count > 1 && rows[1].contains("---")
        let header = hasDivider ? Array(rows[0...1]) : [rows[0]]
        let body = Array(rows[(hasDivider ? 2 : 1)...])
        let headerTokens = NotebookTokens.estimate(header.joined(separator: "\n"))
        var parts: [String] = []
        var current: [String] = []
        var tokens = headerTokens
        for row in body {
            let size = NotebookTokens.estimate(row)
            if tokens + size > targetTokens, !current.isEmpty {
                parts.append((header + current).joined(separator: "\n"))
                current = []
                tokens = headerTokens
            }
            current.append(row)
            tokens += size
        }
        if !current.isEmpty { parts.append((header + current).joined(separator: "\n")) }
        return parts
    }

    private static func pageFrom(_ indices: [Int], blocks: [SourceBlock]) -> Int? {
        indices.compactMap { blocks[$0].page }.min()
    }

    private static func pageTo(_ indices: [Int], blocks: [SourceBlock]) -> Int? {
        indices.compactMap { blocks[$0].page }.max()
    }

    private static func boxes(for indices: [Int], blocks: [SourceBlock]) -> [PageBox] {
        var byPage: [Int: BlockBox] = [:]
        for index in indices {
            guard let page = blocks[index].page, let box = blocks[index].box else { continue }
            byPage[page] = byPage[page].map { $0.union(box) } ?? box
        }
        return byPage.keys.sorted().map { PageBox(page: $0, box: byPage[$0]!) }
    }

    private static func mergeBoxes(_ lhs: [PageBox], _ rhs: [PageBox]) -> [PageBox] {
        var byPage: [Int: BlockBox] = [:]
        for item in lhs + rhs {
            byPage[item.page] = byPage[item.page].map { $0.union(item.box) } ?? item.box
        }
        return byPage.keys.sorted().map { PageBox(page: $0, box: byPage[$0]!) }
    }
}

// MARK: - Text utilities

nonisolated enum NotebookTokens {
    /// Same conservative scale as the prompt breakdown, so budgets add up.
    static func estimate(_ text: String) -> Int {
        PromptComposition.estimatedTokens(text)
    }
}

nonisolated enum NotebookText {
    /// Sentences via `NLTokenizer`, which handles "т. е.", "г." and decimals
    /// better than splitting on periods.
    static func sentences(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var result: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { result.append(sentence) }
            return true
        }
        return result.isEmpty ? [text] : result
    }

    /// Dominant language of a text, e.g. "ru" or "en".
    static func language(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(4_000)))
        return recognizer.dominantLanguage?.rawValue
    }
}
