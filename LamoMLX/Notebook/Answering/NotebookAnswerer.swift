import Foundation
import PDFKit
import os

/// Everything decided before the model writes: the mode, the passages it may
/// read and the request for the engine. `request == nil` means the app
/// answers by itself ("not in the sources").
nonisolated struct NotebookAnswerPlan: Sendable {
    var mode: NotebookAnswerMode
    var query: NotebookQuery
    var passages: [NotebookPassage]
    var request: GroundedRequest?
    /// The model reads summaries or notes instead of the text itself.
    var readsSummaries = false
    /// Nearest passages to show when the sources do not answer.
    var nearest: [NotebookPassage]
    var budget: NotebookBudget
    var profile: NotebookModelProfile
    /// Shown while the plan is prepared or map-reduce runs.
    var note: String?
}

/// Plans a notebook answer for any catalog model. Model-specific decisions
/// come from `NotebookModelProfile` and `NotebookBudget`; this type only
/// combines them with retrieval.
nonisolated struct NotebookAnswerer: Sendable {
    let database: NotebookDatabase
    let retriever: HybridRetriever
    let engine: any InferenceEngineProtocol

    /// Status updates while planning ("читаю 6 разделов…").
    typealias Progress = @Sendable (String) -> Void

    /// Reads the database and compares texts, so it never runs on the main
    /// thread.
    @concurrent
    func plan(
        question: String,
        notebook: Notebook,
        sources: [NotebookSource],
        messages: [NotebookMessage],
        variant: ModelVariant,
        extraResidentBytes: Int,
        allowsFullMode: Bool = true,
        progress: Progress = { _ in }
    ) async -> NotebookAnswerPlan {
        let profile = NotebookModelProfile.profile(for: variant)
        let previousQuestion = messages.last(where: { $0.role == .user })?.text
        let ready = sources.filter { $0.isSelected && $0.isSearchable }
        var query = QueryAnalyzer.analyze(
            question, previousQuestion: previousQuestion, titles: ready.map(\.title))
        let thinking = profile.thinksOnGlobalQuestions && query.intent == .compare
        let budget = NotebookBudget.make(
            variant: variant, profile: profile, thinking: thinking,
            prefillTokensPerSecond: PrefillSpeedStore.speed(for: variant.id),
            extraResidentBytes: extraResidentBytes)

        let sourceIDs = ready.map(\.id)
        let history = NotebookPromptBuilder.history(
            messages, turns: NotebookPromptBuilder.historyTurns(for: profile.tier))
        let historyTokens = history.reduce(0) { $0 + NotebookTokens.estimate($1.text) }
        let token = Self.boundaryToken(notebook.id)

        var plan = NotebookAnswerPlan(
            mode: .notFound, query: query, passages: [], request: nil, nearest: [],
            budget: budget, profile: profile)
        guard !ready.isEmpty else { return plan }

        func request(
            instructions: String, prompt: String, images: [Data] = [], thinking: Bool = false
        ) -> GroundedRequest {
            GroundedRequest(
                instructions: instructions, history: history, prompt: prompt, images: images,
                sampling: thinking ? profile.thinkingSampling : profile.groundedSampling,
                maxTokens: budget.answerTokens, contextTokens: budget.contextTokens,
                thinking: thinking)
        }

        // Full mode: every selected source fits as a stable, cached prefix.
        // It is the best mode for every kind of question, global ones too.
        let totalTokens =
            allowsFullMode && profile.allowsFullMode ? ready.reduce(0) { $0 + $1.tokenCount } : 0
        if totalTokens > 0, totalTokens + historyTokens <= budget.fullModeTokens,
            case .navigation = query.intent
        {
            // Navigation still uses the exact pages below.
        } else if totalTokens > 0, totalTokens + historyTokens <= budget.fullModeTokens {
            let passages = fullPassages(ready)
            if !passages.isEmpty {
                let instructions = NotebookPromptBuilder.instructions(
                    profile: profile, allowsGeneralKnowledge: notebook.allowsGeneralKnowledge,
                    fullSources: NotebookPromptBuilder.passageBlock(passages, token: token))
                let prompt = NotebookPromptBuilder.turnPrompt(
                    question: query.text, passages: nil, language: query.language,
                    intent: query.intent, boundaryToken: token)
                plan.mode = .full
                plan.passages = passages
                plan.request = request(
                    instructions: instructions, prompt: prompt, thinking: thinking)
                return plan
            }
        }

        let instructions = NotebookPromptBuilder.instructions(
            profile: profile, allowsGeneralKnowledge: notebook.allowsGeneralKnowledge)
        // Page images of vision models share the same prefill budget.
        let imageReserve = profile.pageImages * PromptComposition.tokensPerImage
        let passageBudget = max(
            600,
            budget.passageTokens(
                instructionsTokens: NotebookTokens.estimate(instructions),
                historyTokens: historyTokens,
                questionTokens: NotebookTokens.estimate(query.text)) - imageReserve)

        func finish(
            _ passages: [NotebookPassage], mode: NotebookAnswerMode, thinking: Bool
        ) -> NotebookAnswerPlan {
            var result = plan
            let images = pageImages(for: passages, profile: profile, sources: ready)
            let prompt = NotebookPromptBuilder.turnPrompt(
                question: query.text, passages: passages, language: query.language,
                intent: query.intent, boundaryToken: token, labels: profile.labelsPassages,
                describesPlace: query.describesPlace)
            result.mode = mode
            result.passages = passages
            result.request = request(
                instructions: instructions, prompt: prompt, images: images, thinking: thinking)
            return result
        }

        // Navigation: the exact pages or section, no search.
        if case .navigation(let page, let section) = query.intent {
            let passages = navigationPassages(
                page: page, section: section, sources: ready, budget: passageBudget)
            if !passages.isEmpty {
                return finish(passages, mode: .navigation, thinking: false)
            }
        }

        // Questions about whole documents that do not fit. A list or a
        // comparison of something named is searched for instead: a summary
        // does not hold every item.
        if query.isAboutWholeDocuments {
            progress(String(localized: "Собираю обзор источников…"))
            if let passages = summaryPassages(
                ready, query: query, budget: passageBudget, profile: profile)
            {
                var result = finish(passages, mode: .global, thinking: thinking)
                result.readsSummaries = true
                return result
            }
            if profile.mapReduce,
                let passages = await mapReducePassages(
                    ready, query: query, budget: passageBudget, profile: profile,
                    token: token, progress: progress)
            {
                var result = finish(passages, mode: .global, thinking: thinking)
                result.readsSummaries = true
                return result
            }
            let skim = skimPassages(ready, budget: passageBudget)
            if !skim.isEmpty {
                var result = finish(skim, mode: .global, thinking: false)
                result.note = String(
                    localized: "Обзор по началу разделов: конспекты источников ещё готовятся.")
                return result
            }
        }

        progress(String(localized: "Ищу в источниках…"))
        let cited = messages.last(where: { $0.role == .assistant })?.citations.map(\.chunkID) ?? []
        var retrieval = await retriever.retrieve(query, sourceIDs: sourceIDs, cited: cited)
        // The words of the question are not there, and some of the sources are
        // in another language: search in that one too.
        if retrieval.signals.coverage < 0.5, let language = Self.otherLanguage(ready, than: query),
            let translation = await translate(query, into: language)
        {
            query.translation = translation
            plan.query = query
            retrieval = await retriever.retrieve(query, sourceIDs: sourceIDs, cited: cited)
        }
        let needsSeveralPlaces = query.intent == .compare || query.intent == .enumerate
        let passages = ContextAssembler.assemble(
            candidates: retrieval.candidates,
            maxPassages: needsSeveralPlaces ? profile.maxPassages * 3 / 2 : profile.maxPassages,
            tokenBudget: passageBudget, order: profile.passageOrder, database: database,
            expandsBest: needsSeveralPlaces ? 2 : 1,
            coversStems: needsSeveralPlaces ? query.stems : [])

        guard retrieval.isAnswerable, !passages.isEmpty else {
            plan.mode = .notFound
            plan.nearest = Array(
                ContextAssembler.assemble(
                    candidates: retrieval.candidates, maxPassages: 3, tokenBudget: 2_000,
                    order: .documentOrder, database: nil
                ).prefix(3))
            return plan
        }
        return finish(passages, mode: .retrieval, thinking: thinking)
    }

    // MARK: - Another language

    private static func otherLanguage(
        _ sources: [NotebookSource], than query: NotebookQuery
    ) -> String? {
        let languages = sources.compactMap(\.language).filter { $0 != query.language }
        let counts = Dictionary(grouping: languages, by: \.self).mapValues(\.count)
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// Nil when the model did something else than translate.
    private func translate(_ query: NotebookQuery, into language: String) async -> String? {
        let request = UtilityRequest(
            prompt: NotebookPromptBuilder.translationPrompt(query.searchText, language: language),
            maxTokens: 96, contextTokens: 1_024)
        do {
            let text = try await engine.complete(request)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count < query.searchText.count * 3,
                NotebookText.language(of: text) == language
            else { return nil }
            return text
        } catch is CancellationError {
            return nil
        } catch {
            AppLog.notebook.error("The question was not translated: \(error, privacy: .public)")
            return nil
        }
    }

    static func boundaryToken(_ notebookID: UUID) -> String {
        "NB" + String(notebookID.uuidString.filter(\.isHexDigit).prefix(8))
    }

    // MARK: - Full mode

    /// Every chunk of the selected sources, numbered in document order.
    private func fullPassages(_ sources: [NotebookSource]) -> [NotebookPassage] {
        var passages: [NotebookPassage] = []
        for source in sources {
            guard let chunks = database.attempt({ try $0.fetchChunks(sourceID: source.id) }) else { continue }
            for chunk in chunks {
                passages.append(
                    NotebookPassage(number: passages.count + 1, chunks: [chunk], score: 1))
            }
        }
        return passages
    }

    // MARK: - Navigation

    private func navigationPassages(
        page: Int?, section: String?, sources: [NotebookSource], budget: Int
    ) -> [NotebookPassage] {
        var chunks: [RetrievedChunk] = []
        if let page {
            for source in sources where source.pageCount > page {
                if let found = database.attempt({ try $0.fetchChunks(sourceID: source.id, pages: page...page) }) {
                    chunks.append(contentsOf: found)
                }
            }
        } else if let section {
            for source in sources {
                guard let sections = database.attempt({ try $0.fetchSections(sourceID: source.id) })
                else { continue }
                guard let match = sections.first(where: { Self.title($0.title, matches: section) })
                else {
                    // Clauses of a contract are numbered paragraphs, not headings.
                    let all = database.attempt({ try $0.fetchChunks(sourceID: source.id) }) ?? []
                    chunks.append(contentsOf: all.filter { Self.clause(section, startsIn: $0.chunk.text) })
                    continue
                }
                // The section and its subsections.
                var included: Set<Int> = [match.ordinal]
                for candidate in sections where candidate.ordinal > match.ordinal {
                    guard let parent = candidate.parentOrdinal, included.contains(parent) else {
                        if candidate.level <= match.level { break }
                        continue
                    }
                    included.insert(candidate.ordinal)
                }
                if let all = database.attempt({ try $0.fetchChunks(sourceID: source.id) }) {
                    chunks.append(
                        contentsOf: all.filter { included.contains($0.chunk.sectionOrdinal) })
                }
            }
        }
        var used = 0
        var passages: [NotebookPassage] = []
        for chunk in chunks {
            guard used + chunk.chunk.tokens <= budget else { break }
            used += chunk.chunk.tokens
            passages.append(NotebookPassage(number: passages.count + 1, chunks: [chunk], score: 1))
        }
        return passages
    }

    /// A line that starts with the number: "4.2. Пеня …", "4.2.1 …".
    static func clause(_ number: String, startsIn text: String) -> Bool {
        let pattern = #"(?m)^\s*(?:[-•*]\s*)?"# + NSRegularExpression.escapedPattern(for: number)
            + #"(?:[.)]|\s|$)"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    /// "3" matches "3 Итоги", "Глава 3", "Chapter 3. Results", "3.1" does
    /// not match "13".
    static func title(_ title: String, matches number: String) -> Bool {
        let lower = title.lowercased()
        let pattern = #"(^|[^\d.])"# + NSRegularExpression.escapedPattern(for: number)
            + #"($|[^\d])"#
        guard lower.range(of: pattern, options: .regularExpression) != nil else { return false }
        if lower.hasPrefix(number) { return true }
        return ["глава", "раздел", "часть", "chapter", "section", "part", "пункт", "§"]
            .contains { lower.hasPrefix($0) }
    }

    // MARK: - Global questions

    /// Section summaries written during enrichment, relevant ones first for
    /// comparisons, in document order for overviews.
    private func summaryPassages(
        _ sources: [NotebookSource], query: NotebookQuery, budget: Int,
        profile: NotebookModelProfile
    ) -> [NotebookPassage]? {
        var items: [(chunk: RetrievedChunk, order: Int, relevance: Double)] = []
        var covered = 0
        var total = 0
        for (sourceIndex, source) in sources.enumerated() {
            guard let sections = database.attempt({ try $0.fetchSections(sourceID: source.id) }),
                let chunks = database.attempt({ try $0.fetchChunks(sourceID: source.id) })
            else { continue }
            let firstChunk = Dictionary(
                chunks.map { ($0.chunk.sectionOrdinal, $0) }, uniquingKeysWith: { a, _ in a })
            if let summary = source.summary, !summary.isEmpty, let first = chunks.first {
                var synthetic = first
                synthetic.chunk.text = summary
                synthetic.chunk.headingPath = Self.overviewTitle
                items.append((synthetic, sourceIndex * 100_000 - 1, 1))
            }
            for section in sections {
                guard let anchor = firstChunk[section.ordinal] else { continue }
                total += 1
                guard let summary = section.summary, !summary.isEmpty else { continue }
                covered += 1
                var synthetic = anchor
                synthetic.chunk.text = summary
                let relevance = TextTokens.coverage(
                    of: query.stems, in: summary + " " + section.title)
                items.append((synthetic, sourceIndex * 100_000 + section.ordinal, relevance))
            }
        }
        // Mostly unsummarized sources would give a lopsided overview.
        guard total > 0, Double(covered) / Double(total) >= 0.7 else { return nil }

        var ranked = items
        if query.intent != .overview {
            ranked.sort { $0.relevance > $1.relevance }
        }
        var picked: [(chunk: RetrievedChunk, order: Int)] = []
        var used = 0
        let limit = profile.maxPassages * 3
        for item in ranked {
            let tokens = NotebookTokens.estimate(item.chunk.chunk.text)
            guard used + tokens <= budget, picked.count < limit else { continue }
            picked.append((item.chunk, item.order))
            used += tokens
        }
        guard !picked.isEmpty else { return nil }
        picked.sort { $0.order < $1.order }
        return picked.enumerated().map { index, item in
            var chunk = item.chunk
            chunk.chunk.tokens = NotebookTokens.estimate(chunk.chunk.text)
            return NotebookPassage(number: index + 1, chunks: [chunk], score: 1)
        }
    }

    /// Without summaries a large model reads groups of sections and writes
    /// short notes; the answer is written from the notes. Bounded by the
    /// time budget: at most as many groups as fit in a few prefills.
    private func mapReducePassages(
        _ sources: [NotebookSource], query: NotebookQuery, budget: Int,
        profile: NotebookModelProfile, token: String, progress: Progress
    ) async -> [NotebookPassage]? {
        var groups: [[RetrievedChunk]] = []
        let groupTokens = 2_400
        for source in sources {
            guard let chunks = database.attempt({ try $0.fetchChunks(sourceID: source.id) }) else { continue }
            var current: [RetrievedChunk] = []
            var used = 0
            for chunk in chunks {
                if used + chunk.chunk.tokens > groupTokens, !current.isEmpty {
                    groups.append(current)
                    current = []
                    used = 0
                }
                current.append(chunk)
                used += chunk.chunk.tokens
            }
            if !current.isEmpty { groups.append(current) }
        }
        guard groups.count > 1, groups.count <= 12 else { return nil }

        var notes: [NotebookPassage] = []
        for (index, group) in groups.enumerated() {
            if Task.isCancelled { return nil }
            progress(String(localized: "Читаю часть \(index + 1) из \(groups.count)…"))
            let local = group.enumerated().map { offset, chunk in
                NotebookPassage(number: offset + 1, chunks: [chunk], score: 1)
            }
            let prompt = NotebookPromptBuilder.mapPrompt(
                question: query.text, passages: local, language: query.language, token: token)
            let output: String
            do {
                output = try await engine.complete(
                    UtilityRequest(prompt: prompt, maxTokens: 220, contextTokens: 4_096))
            } catch is CancellationError {
                return nil
            } catch {
                AppLog.notebook.error("A part was not read: \(error, privacy: .public)")
                continue
            }
            guard !output.isEmpty, !output.uppercased().hasPrefix("NONE") else { continue }
            // Each note keeps a link to the chunk it cites, so verification
            // and the citation sheet point at real text.
            let cited = CitationParser.numbers(in: output).compactMap { number in
                local.first { $0.number == number }?.chunks.first
            }
            var anchor = cited.first ?? group[0]
            anchor.chunk.text = CitationParser.strippingMarkers(output)
            anchor.chunk.tokens = NotebookTokens.estimate(anchor.chunk.text)
            notes.append(NotebookPassage(number: notes.count + 1, chunks: [anchor], score: 1))
        }
        guard !notes.isEmpty else { return nil }
        var used = 0
        return notes.filter { note in
            used += note.tokens
            return used <= budget
        }
    }

    /// An answer written from summaries cites summaries. The reader wants the
    /// text of the document, so every citation moves to the passage of the
    /// same section that says it.
    func locatingSummaries(
        _ citations: [NotebookCitation], in passages: [NotebookPassage]
    ) -> [NotebookCitation] {
        citations.map { citation in
            guard
                let anchor = passages.lazy.flatMap(\.chunks).first(where: {
                    $0.id == citation.chunkID && $0.chunk.text == citation.passage
                }),
                let chunks = database.attempt({ try $0.fetchChunks(sourceID: citation.sourceID) })
            else { return citation }
            // The overview of a source stands for all of it.
            let isOverview = anchor.chunk.headingPath == Self.overviewTitle
            let section = chunks.filter {
                isOverview || $0.chunk.sectionOrdinal == anchor.chunk.sectionOrdinal
            }
            let stems = TextTokens.informativeStems(citation.quote)
            guard
                let best = section.max(by: {
                    TextTokens.coverage(of: stems, in: $0.chunk.text)
                        < TextTokens.coverage(of: stems, in: $1.chunk.text)
                })
            else { return citation }
            return CitationVerifier.citation(
                number: citation.number,
                passage: NotebookPassage(number: citation.number, chunks: [best], score: 1),
                claims: [citation.quote], support: citation.support)
        }
    }

    private static var overviewTitle: String { String(localized: "Обзор источника") }

    /// The start of every section: heading and first passage, spread evenly
    /// over the documents when they do not all fit.
    private func skimPassages(_ sources: [NotebookSource], budget: Int) -> [NotebookPassage] {
        var firsts: [RetrievedChunk] = []
        for source in sources {
            guard let chunks = database.attempt({ try $0.fetchChunks(sourceID: source.id) }) else { continue }
            var seen = Set<Int>()
            for chunk in chunks where seen.insert(chunk.chunk.sectionOrdinal).inserted {
                firsts.append(chunk)
            }
        }
        guard !firsts.isEmpty else { return [] }
        let average = max(1, firsts.reduce(0) { $0 + $1.chunk.tokens } / firsts.count)
        let capacity = max(1, budget / average)
        let step = max(1, Int((Double(firsts.count) / Double(capacity)).rounded(.up)))
        var used = 0
        var passages: [NotebookPassage] = []
        for (index, chunk) in firsts.enumerated() where index % step == 0 {
            guard used + chunk.chunk.tokens <= budget else { break }
            used += chunk.chunk.tokens
            passages.append(NotebookPassage(number: passages.count + 1, chunks: [chunk], score: 1))
        }
        return passages
    }

    // MARK: - Page images

    /// Vision models see the page itself when a passage comes from a table,
    /// a chart or a page whose OCR is uncertain.
    private func pageImages(
        for passages: [NotebookPassage], profile: NotebookModelProfile,
        sources: [NotebookSource]
    ) -> [Data] {
        guard profile.pageImages > 0 else { return [] }
        let byID = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var images: [Data] = []
        var seen = Set<String>()
        for passage in passages.sorted(by: { $0.score > $1.score }) {
            guard images.count < profile.pageImages,
                let source = byID[passage.sourceID], let page = passage.page,
                source.kind == .pdf || source.kind == .image
            else { continue }
            let key = "\(source.id)#\(page)"
            guard !seen.contains(key) else { continue }
            let pages = database.attempt { try $0.fetchPages(sourceID: source.id) } ?? []
            let info = pages.first { $0.index == page }
            let wantsImage =
                passage.hasTable || info?.hasVisualContent == true
                || (info?.origin != .textLayer && (info?.quality ?? 1) < 0.75)
            guard wantsImage, let data = Self.renderPage(source: source, page: page, database: database)
            else { continue }
            seen.insert(key)
            images.append(data)
        }
        return images
    }

    static func renderPage(source: NotebookSource, page: Int, database: NotebookDatabase) -> Data? {
        guard let url = database.fileURL(for: source) else { return nil }
        switch source.kind {
        case .pdf:
            guard let document = PDFDocument(url: url), let pdfPage = document.page(at: page),
                let image = PDFPageRenderer.image(page: pdfPage, maxPixelSize: 1_280)
            else { return nil }
            return ChatImage.prepare(image, maxPixelSize: 1_280)?.data
        case .image:
            guard let data = try? Data(contentsOf: url) else { return nil }
            return ChatImage.prepare(data, maxPixelSize: 1_280)?.data
        default:
            return nil
        }
    }
}
