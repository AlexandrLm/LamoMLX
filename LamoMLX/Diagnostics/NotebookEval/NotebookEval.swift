import Foundation

/// Measures the notebook on a fixed set of questions with known answers:
/// does retrieval find the right passage, does the gate refuse exactly the
/// questions the sources do not answer, and, with `--generate`, does the
/// model answer correctly and cite the right source.
///
///     LamoMLX --notebook-eval bundle.json --configs fts,system,gemma,gemma+rerank \
///       --out result.jsonl [--generate] [--shard 1/4] [--download]
///
/// `-` reads the bundle from stdin, for the sandboxed app. The set lives in
/// `Benchmarks/notebook`.
enum NotebookEval {
    struct Options: Sendable {
        var bundle: String?
        var output: String?
        var configurations: String?
        var generates = false
        /// "2/4" runs the second quarter of the questions.
        var shard: String?
        var downloads = false
    }

    nonisolated struct Bundle: Decodable, Sendable {
        nonisolated struct Document: Decodable, Sendable {
            var id: String
            var title: String
            var text: String
        }

        nonisolated struct Question: Decodable, Sendable {
            var id: String
            var document: String?
            var language: String
            var kind: String
            var question: String
            var previous: String?
            var evidence: String?
            var answer: [[String]]
        }

        var documents: [Document]
        var questions: [Question]
    }

    nonisolated struct Record: Encodable, Sendable {
        var id: String
        var config: String
        var kind: String
        var language: String
        var question: String
        var isAnswerable: Bool
        /// 1-based place of the first passage with the evidence.
        var rank: Int?
        var passedGate: Bool
        var gemmaCosine: Double?
        var systemCosine: Double?
        var coverage: Double
        var rerank: Double?
        var seconds: Double
        /// Search score, reranker score and whether the passage has the
        /// evidence, for tuning the mix without another run.
        var passages: [[Double]]
        // With `--generate`
        var intent: String?
        var mode: String?
        /// Search, reading and writing together.
        var answerSeconds: Double?
        var evidenceInPrompt: Bool?
        var correct: Bool?
        var refused: Bool?
        var citesEvidence: Bool?
        var answer: String?
    }

    /// One way to search.
    nonisolated struct Configuration: Sendable {
        var name: String
        var usesVectors: Bool
        var usesGemma: Bool
        var usesReranker: Bool

        init?(_ name: String) {
            let parts = name.split(separator: "+").map(String.init)
            guard let base = parts.first, ["fts", "system", "gemma"].contains(base),
                parts.dropFirst().allSatisfy({ $0 == "rerank" })
            else { return nil }
            self.name = name
            usesVectors = base != "fts"
            usesGemma = base == "gemma"
            usesReranker = parts.contains("rerank")
        }
    }

    static func run(_ options: Options) async {
        setvbuf(stdout, nil, _IONBF, 0)
        do {
            try await evaluate(options)
            exit(0)
        } catch {
            print("NOTEBOOK EVAL FAILED: \(error)")
            exit(1)
        }
    }

    private struct Failure: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    private static func evaluate(_ options: Options) async throws {
        // A process without a window is napped after half a minute.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical], reason: "Benchmark")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let data: Data?
        if let path = options.bundle, path != "-" {
            data = try? Data(contentsOf: URL(fileURLWithPath: path))
        } else {
            data = FileHandle.standardInput.readDataToEndOfFile()
        }
        guard let data else { throw Failure("cannot read the bundle") }
        let bundle = try JSONDecoder().decode(Bundle.self, from: data)
        let questions = Self.shard(bundle.questions, options.shard)

        let names = (options.configurations ?? "fts,system,gemma,gemma+rerank")
            .split(separator: ",").map(String.init)
        let configurations = try names.map { name in
            guard let configuration = Configuration(name) else {
                throw Failure("unknown configuration \(name)")
            }
            return configuration
        }
        if options.downloads {
            if configurations.contains(where: \.usesGemma), !TextEmbeddingService.isDownloaded() {
                print("downloading EmbeddingGemma")
                _ = try await TextEmbeddingService.shared.download { _ in }
            }
            if configurations.contains(where: \.usesReranker), !RerankerService.isDownloaded() {
                print("downloading the reranker")
                try await RerankerService.shared.download { _ in }
            }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("notebook-eval-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let engine: InferenceEngine?
        let variant = ChatModel.storedVariant(defaults: .standard)
        if options.generates {
            guard ModelLibrary.isCached(variant) else { throw Failure("\(variant.id) is not cached") }
            let loaded = InferenceEngine()
            try await loaded.load(
                model: variant, settings: variant.adaptedSettings(.defaults), history: [],
                progress: { _ in })
            engine = loaded
            print("model \(variant.id)")
        } else {
            engine = nil
        }

        // Written one by one: a run that is stopped keeps what it has.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var output: FileHandle?
        if let path = options.output {
            guard FileManager.default.createFile(atPath: path, contents: nil) else {
                throw Failure("cannot write to \(path)")
            }
            output = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        }
        defer { try? output?.close() }

        var indexes: [Bool: Index] = [:]
        for configuration in configurations {
            if configuration.usesGemma, !TextEmbeddingService.isDownloaded() {
                print("SKIP \(configuration.name): EmbeddingGemma is not downloaded")
                continue
            }
            if configuration.usesReranker, !RerankerService.isDownloaded() {
                print("SKIP \(configuration.name): the reranker is not downloaded")
                continue
            }
            if indexes[configuration.usesGemma] == nil {
                indexes[configuration.usesGemma] = try await Index(
                    bundle: bundle, usesGemma: configuration.usesGemma,
                    directory: root.appendingPathComponent(
                        configuration.usesGemma ? "gemma" : "system"))
            }
            guard let index = indexes[configuration.usesGemma] else { continue }
            let retriever = HybridRetriever(
                database: index.database, vectorIndex: index.vectors, embedder: index.embedder,
                reranker: configuration.usesReranker ? RerankerService.shared : nil,
                usesVectors: configuration.usesVectors)

            var batch: [Record] = []
            for question in questions {
                var record = await Self.retrieve(question, configuration, retriever)
                if let engine {
                    await Self.generate(
                        question, index: index, retriever: retriever, engine: engine,
                        variant: variant, into: &record)
                }
                batch.append(record)
                try output?.write(contentsOf: encoder.encode(record) + Data("\n".utf8))
            }
            NotebookEvalReport.print(batch, title: configuration.name)
        }
    }

    private static func shard(
        _ questions: [Bundle.Question], _ shard: String?
    ) -> [Bundle.Question] {
        let parts = (shard ?? "").split(separator: "/").compactMap { Int($0) }
        guard parts.count == 2, parts[1] > 0 else { return questions }
        return questions.enumerated().filter { $0.offset % parts[1] == parts[0] - 1 }.map(\.element)
    }

    // MARK: - Index

    /// The documents, indexed once per embedding model.
    private struct Index {
        let database: NotebookDatabase
        let vectors: NotebookVectorIndex
        let embedder: NotebookEmbedder
        let notebook: Notebook
        var sources: [NotebookSource]
        /// Document id in the bundle to source id.
        var sourceIDs: [String: UUID] = [:]

        init(bundle: Bundle, usesGemma: Bool, directory: URL) async throws {
            database = try NotebookDatabase(directory: directory)
            vectors = NotebookVectorIndex(database: database)
            embedder = NotebookEmbedder(usesGemma: usesGemma)
            notebook = Notebook(title: "Eval")
            try database.insert(notebook)
            let ingestor = NotebookIngestor(
                database: database, vectorIndex: vectors, embedder: embedder)
            let started = Date.now
            for document in bundle.documents {
                let source = try SourceImporter.importText(
                    document.text, title: document.title, notebookID: notebook.id,
                    database: database)
                sourceIDs[document.id] = source.id
            }
            let finished = AsyncStream<NotebookSource>.makeStream()
            await ingestor.setHandler { event in
                switch event {
                case .ready(let source), .failed(let source): finished.continuation.yield(source)
                case .updated: break
                }
            }
            for id in sourceIDs.values { await ingestor.enqueue(id) }
            sources = []
            for await source in finished.stream {
                guard source.status == .ready else {
                    throw Failure("\(source.title): \(source.error ?? "not indexed")")
                }
                sources.append(source)
                if sources.count == bundle.documents.count { break }
            }
            let chunks = try sources.reduce(0) { try $0 + database.fetchChunks(sourceID: $1.id).count }
            Swift.print(
                String(
                    format: "indexed %d documents, %d chunks, %@ vectors, %.1f s", sources.count,
                    chunks, usesGemma ? "gemma" : "system", Date.now.timeIntervalSince(started)))
        }
    }

    // MARK: - Questions

    private static func retrieve(
        _ question: Bundle.Question, _ configuration: Configuration, _ retriever: HybridRetriever
    ) async -> Record {
        let query = QueryAnalyzer.analyze(
            question.question, previousQuestion: question.previous)
        let started = Date.now
        let sourceIDs = (try? retriever.database.fetchNotebooks())?.first.flatMap {
            try? retriever.database.fetchSources(notebookID: $0.id).map(\.id)
        }
        let result = await retriever.retrieve(query, sourceIDs: sourceIDs ?? [])
        let rank = question.evidence.flatMap { evidence in
            result.candidates.firstIndex { Self.contains($0.chunk.text, evidence) }
        }
        return Record(
            id: question.id, config: configuration.name, kind: question.kind,
            language: question.language, question: question.question,
            isAnswerable: question.document != nil, rank: rank.map { $0 + 1 },
            passedGate: result.isAnswerable, gemmaCosine: result.signals.gemmaCosine,
            systemCosine: result.signals.systemCosine, coverage: result.signals.coverage,
            rerank: result.signals.rerank, seconds: Date.now.timeIntervalSince(started),
            passages: result.candidates.map { candidate in
                let score = result.scores[candidate.id]
                let hit = question.evidence.map { contains(candidate.chunk.text, $0) } ?? false
                return [score?.search ?? 0, score?.rerank ?? -1, hit ? 1 : 0]
            })
    }

    private static func generate(
        _ question: Bundle.Question, index: Index, retriever: HybridRetriever,
        engine: InferenceEngine, variant: ModelVariant, into record: inout Record
    ) async {
        let answerer = NotebookAnswerer(
            database: index.database, retriever: retriever, engine: engine)

        func ask(
            _ text: String, after history: [NotebookMessage]
        ) async throws -> (plan: NotebookAnswerPlan, answer: VerifiedAnswer?) {
            let plan = await answerer.plan(
                question: text, notebook: index.notebook, sources: index.sources,
                messages: history, variant: variant, extraResidentBytes: 0,
                allowsFullMode: false)
            guard let request = plan.request else { return (plan, nil) }
            var output = ""
            for try await event in engine.stream(grounded: request) {
                if case .text(let chunk) = event { output += chunk }
            }
            output = AnswerCleanup.splitReasoning(output).answer
            return (plan, CitationVerifier.verify(answer: output, passages: plan.passages))
        }

        let plan: NotebookAnswerPlan
        let answer: VerifiedAnswer?
        do {
            // A follow-up is asked after a real answer, as in the app.
            var history: [NotebookMessage] = []
            if let previous = question.previous {
                let first = try await ask(previous, after: [])
                history = [
                    NotebookMessage(notebookID: index.notebook.id, role: .user, text: previous),
                    NotebookMessage(
                        notebookID: index.notebook.id, role: .assistant,
                        text: first.answer?.text ?? "The sources do not say.",
                        citations: first.answer?.citations ?? [], mode: first.plan.mode),
                ]
            }
            let started = Date.now
            (plan, answer) = try await ask(question.question, after: history)
            record.answerSeconds = Date.now.timeIntervalSince(started)
        } catch {
            record.answer = "error: \(error)"
            record.correct = false
            return
        }
        record.intent = "\(plan.query.intent)"
        record.mode = plan.mode.rawValue
        record.evidenceInPrompt = question.evidence.map { evidence in
            plan.passages.contains { contains($0.text, evidence) }
        }
        guard let verified = answer else {
            record.refused = true
            record.correct = question.document == nil
            return
        }
        record.answer = verified.text
        record.refused = verified.saysNotFound
        if question.document == nil {
            record.correct = verified.saysNotFound
        } else {
            let plain = Self.normalize(CitationParser.strippingMarkers(verified.text)).lowercased()
            record.correct =
                !verified.saysNotFound
                && question.answer.allSatisfy { group in
                    group.contains { plain.contains(Self.normalize($0).lowercased()) }
                }
            let expected = question.document.flatMap { index.sourceIDs[$0] }
            record.citesEvidence = verified.citations.contains { $0.sourceID == expected }
        }
    }

    private static func contains(_ text: String, _ evidence: String) -> Bool {
        normalize(text).contains(normalize(evidence))
    }

    private static func normalize(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// The summary table of one configuration.
nonisolated enum NotebookEvalReport {
    static func print(_ records: [NotebookEval.Record], title: String) {
        let answerable = records.filter(\.isAnswerable)
        let negatives = records.filter { !$0.isAnswerable }
        func share(_ part: Int, _ whole: Int) -> String {
            whole == 0 ? "—" : String(format: "%5.1f%% (%d/%d)", 100 * Double(part) / Double(whole), part, whole)
        }
        func recall(_ limit: Int, _ rows: [NotebookEval.Record]) -> Int {
            rows.filter { ($0.rank ?? .max) <= limit }.count
        }
        Swift.print("\n== \(title)")
        for limit in [1, 3, 5] {
            Swift.print("  evidence in top \(limit): \(share(recall(limit, answerable), answerable.count))")
        }
        for kind in Array(Set(answerable.map(\.kind))).sorted() {
            let rows = answerable.filter { $0.kind == kind }
            let correct = rows.filter { $0.correct == true }.count
            Swift.print(
                "    \(kind): top 3 \(share(recall(3, rows), rows.count))"
                    + (rows.contains { $0.correct != nil }
                        ? ", correct \(share(correct, rows.count))" : ""))
        }
        Swift.print("  wrongly refused: \(share(answerable.filter { !$0.passedGate }.count, answerable.count))")
        for kind in ["negative", "offtopic"] {
            let rows = negatives.filter { $0.kind == kind }
            Swift.print("  \(kind) let through: \(share(rows.filter(\.passedGate).count, rows.count))")
        }
        let seconds = records.map(\.seconds).sorted()
        if !seconds.isEmpty {
            Swift.print(
                String(
                    format: "  search: median %.0f ms, p95 %.0f ms", seconds[seconds.count / 2] * 1000,
                    seconds[min(seconds.count - 1, seconds.count * 95 / 100)] * 1000))
        }
        guard records.contains(where: { $0.correct != nil }) else { return }
        Swift.print("  correct answers: \(share(answerable.filter { $0.correct == true }.count, answerable.count))")
        Swift.print("  cites the right source: \(share(answerable.filter { $0.citesEvidence == true }.count, answerable.count))")
        Swift.print("  refuses when it should: \(share(negatives.filter { $0.correct == true }.count, negatives.count))")
    }
}
