import CoreGraphics
import CoreText
import Foundation

/// End-to-end notebook check on a real model: ingestion of a Markdown note
/// and a generated PDF, full-context and retrieval answers, prefix caching,
/// citation verification and the "not in the sources" path. DEBUG only;
/// prints a report and exits like the other smoke tests.
///
///     LAMOMLX_VARIANT_ID=mlx-community/Qwen3.5-2B-4bit \
///       LamoMLX.app/Contents/MacOS/LamoMLX --notebook-smoke-test
enum NotebookSmokeTest {
    static func run() async {
        #if DEBUG
            // Unbuffered, so a run stopped by a timeout still shows how far it got.
            setvbuf(stdout, nil, _IONBF, 0)
            if let path = ProcessInfo.processInfo.environment["LAMOMLX_NOTEBOOK_INGEST"] {
                await ingestOnly(URL(fileURLWithPath: path))
            }
            let variant = InferenceEngine.smokeVariant() ?? ModelCatalog.defaultVariant
            print("NOTEBOOK SMOKE: \(variant.id)")
            // A smoke run must not start a multi-gigabyte download.
            let library = ModelLibrary()
            guard library.isDownloaded(variant) else {
                let cached = ModelCatalog.variants.filter { library.isDownloaded($0) }.map(\.id)
                print("NOTEBOOK SMOKE FAILED: \(variant.id) is not downloaded. Cached: \(cached)")
                exit(2)
            }
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("notebook-smoke-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }

            do {
                let database = try NotebookDatabase(directory: directory)
                let notebook = Notebook(title: "Smoke")
                try database.insert(notebook)
                let index = NotebookVectorIndex(database: database)
                let ingestor = NotebookIngestor(database: database, vectorIndex: index)

                let note = try SourceImporter.importText(
                    Self.report, title: "Годовой отчёт", notebookID: notebook.id,
                    database: database)
                let pdfURL = directory.appendingPathComponent("ladoga.pdf")
                try Self.makePDF().write(to: pdfURL)
                let pdf = try SourceImporter.importFile(
                    pdfURL, notebookID: notebook.id, database: database)

                let started = Date()
                let ready = await Self.ingest([note.id, pdf.id], ingestor: ingestor)
                print(
                    String(
                        format: "NOTEBOOK SMOKE: ingested %d sources in %.1fs", ready.count,
                        Date().timeIntervalSince(started)))
                for source in ready {
                    print(
                        "  \(source.title): \(source.status.rawValue), \(source.pageCount) pp, \(source.tokenCount) tok, lang \(source.language ?? "?")"
                    )
                }
                guard ready.count == 2, ready.allSatisfy({ $0.status == .ready }) else {
                    print("NOTEBOOK SMOKE FAILED: ingestion")
                    exit(1)
                }
                let pdfPages = try database.fetchPages(sourceID: pdf.id)
                print("  PDF pages: \(pdfPages.map { "\($0.origin.rawValue)/\(String(format: "%.2f", $0.quality))" })")

                let engine = InferenceEngine()
                try await engine.load(
                    model: variant, settings: variant.adaptedSettings(.defaults), history: [],
                    progress: { _ in })
                print("NOTEBOOK SMOKE: model loaded")

                let answerer = NotebookAnswerer(
                    database: database,
                    retriever: HybridRetriever(
                        database: database, vectorIndex: index, embedder: .shared,
                        reranker: RerankerService.isDownloaded() ? RerankerService.shared : nil),
                    engine: engine)

                var failures: [String] = []
                for allowsFull in [true, false] {
                    print("\nNOTEBOOK SMOKE: mode \(allowsFull ? "full" : "retrieval")")
                    await engine.resetGroundedSession()
                    var history: [NotebookMessage] = []
                    let only = ProcessInfo.processInfo.environment["LAMOMLX_NOTEBOOK_ONLY"]
                        .flatMap(Int.init)
                    for (number, check) in Self.checks.enumerated()
                    where only == nil || only == number + 1 {
                        let result = await Self.ask(
                            check.question, notebook: notebook, sources: ready,
                            history: history, variant: variant, answerer: answerer,
                            engine: engine, allowsFullMode: allowsFull)
                        failures += check.evaluate(result, allowsFull: allowsFull)
                        history.append(
                            NotebookMessage(notebookID: notebook.id, role: .user, text: check.question))
                        history.append(
                            NotebookMessage(
                                notebookID: notebook.id, role: .assistant, text: result.text))
                    }
                }

                if failures.isEmpty {
                    print("\nNOTEBOOK SMOKE OK")
                    exit(0)
                }
                print("\nNOTEBOOK SMOKE FAILED:")
                for failure in failures { print("  - \(failure)") }
                exit(1)
            } catch {
                print("NOTEBOOK SMOKE FAILED: \(error)")
                exit(1)
            }
        #endif
    }

    #if DEBUG
        struct Result {
            var mode: NotebookAnswerMode
            var text: String
            var verified: VerifiedAnswer
            var info: InferenceInfo?
            var passages: Int
        }

        struct Check {
            var question: String
            /// Lower-cased fragments one of which the answer must contain.
            var expected: [String]
            var expectsNotFound = false
            var expectsCachedPrefix = false

            func evaluate(_ result: Result, allowsFull: Bool) -> [String] {
                var failures: [String] = []
                let lower = result.text.lowercased()
                if expectsNotFound {
                    if result.mode != .notFound, !result.verified.saysNotFound,
                        !result.verified.citations.isEmpty
                    {
                        failures.append("\(question): expected 'not found', got a cited answer")
                    }
                    return failures
                }
                if !expected.isEmpty, !expected.contains(where: { lower.contains($0) }) {
                    failures.append("\(question): missing \(expected)")
                }
                if result.verified.citations.isEmpty {
                    failures.append("\(question): no verified citations")
                }
                if expectsCachedPrefix, allowsFull, (result.info?.cachedPromptTokens ?? 0) == 0 {
                    failures.append("\(question): full-mode prefix was not reused")
                }
                return failures
            }
        }

        static let checks: [Check] = [
            Check(
                question: "Сколько сотрудников было в компании «Северный ветер» на конец 2024 года?",
                expected: ["418"]),
            Check(
                question: "А где находится её главный офис?",
                expected: ["петрозаводск"], expectsCachedPrefix: true),
            Check(
                question: "Какой бюджет у проекта «Ладога» и когда его завершат?",
                expected: ["7,5", "7.5"]),
            Check(
                question: "Какой цвет логотипа компании?", expected: [], expectsNotFound: true),
            Check(question: "О чём эти документы? Кратко.", expected: []),
        ]

        static func ask(
            _ question: String, notebook: Notebook, sources: [NotebookSource],
            history: [NotebookMessage], variant: ModelVariant, answerer: NotebookAnswerer,
            engine: InferenceEngine, allowsFullMode: Bool
        ) async -> Result {
            let plan = await answerer.plan(
                question: question, notebook: notebook, sources: sources, messages: history,
                variant: variant, extraResidentBytes: 0, allowsFullMode: allowsFullMode)
            print("\nQ: \(question)")
            print("  mode \(plan.mode.rawValue), passages \(plan.passages.count), intent \(plan.query.intent)")
            guard let request = plan.request else {
                print("  A: (not found) nearest \(plan.nearest.count)")
                return Result(
                    mode: plan.mode, text: "",
                    verified: VerifiedAnswer(
                        text: "", citations: [], supportRatio: 0, claimCount: 0,
                        saysNotFound: true),
                    info: nil, passages: 0)
            }
            var text = ""
            var reasoning = ""
            var info: InferenceInfo?
            do {
                for try await event in engine.stream(grounded: request) {
                    switch event {
                    case .text(let chunk): text += chunk
                    case .reasoning(let chunk): reasoning += chunk
                    case .info(let value): info = value
                    default: break
                    }
                }
            } catch {
                print("  stream error: \(error)")
            }
            if let info { PrefillSpeedStore.record(info, variantID: variant.id) }
            let split = AnswerCleanup.splitReasoning(text)
            if !split.reasoning.isEmpty {
                print("  stray </think>: \(split.reasoning.count) chars moved to reasoning")
                text = split.answer
            }
            let verified = CitationVerifier.verify(answer: text, passages: plan.passages)
            print("  A: \(verified.text)")
            print(
                "  citations \(verified.citations.map(\.number)), support \(String(format: "%.2f", verified.supportRatio)), claims \(verified.claimCount), notFound \(verified.saysNotFound)"
            )
            for citation in verified.citations {
                print(
                    "    [\(citation.number)] \(citation.sourceTitle) p.\(citation.page.map { "\($0 + 1)" } ?? "-") boxes \(citation.boxes.count): \(citation.quote.prefix(90))"
                )
            }
            if !reasoning.isEmpty {
                print("  reasoning \(reasoning.count) chars: \(reasoning.suffix(300))")
            }
            if text.isEmpty || ProcessInfo.processInfo.environment["LAMOMLX_NOTEBOOK_RAW"] == "1" {
                print("  raw: \(text.prefix(600))")
            }
            if let info {
                print("  stop \(String(describing: info.stopReason)), generated \(info.generatedTokens)")
                print(
                    "  prompt \(info.promptTokens) tok (cached \(info.cachedPromptTokens)), prefill \(String(format: "%.2f", info.promptSeconds))s, \(String(format: "%.1f", info.tokensPerSecond)) tok/s"
                )
            }
            return Result(
                mode: plan.mode, text: text, verified: verified, info: info,
                passages: plan.passages.count)
        }

        /// Ingests one file with no model and prints the process footprint
        /// every half second: `LAMOMLX_NOTEBOOK_INGEST=/path/file.pdf`. With
        /// `LAMOMLX_NOTEBOOK_OCR=1` OvisOCR3 reads it and the text is printed.
        static func ingestOnly(_ url: URL) async -> Never {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("notebook-ingest-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let sampler = Task.detached {
                var peak = 0
                let started = Date()
                while !Task.isCancelled {
                    let now = SystemProbe.processFootprint() ?? 0
                    peak = max(peak, now)
                    print(
                        String(
                            format: "  t=%5.1fs footprint %5d MB (peak %5d MB)",
                            Date().timeIntervalSince(started), now >> 20, peak >> 20))
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            do {
                let database = try NotebookDatabase(directory: directory)
                let notebook = Notebook(title: "Ingest")
                try database.insert(notebook)
                let index = NotebookVectorIndex(database: database)
                let ingestor = NotebookIngestor(database: database, vectorIndex: index)
                var source = try SourceImporter.importFile(
                    url, notebookID: notebook.id, database: database)
                let readsWithModel =
                    ProcessInfo.processInfo.environment["LAMOMLX_NOTEBOOK_OCR"] == "1"
                if readsWithModel {
                    guard DocumentOCREngine.isDownloaded() else {
                        print("NOTEBOOK INGEST FAILED: OvisOCR3 is not downloaded")
                        exit(2)
                    }
                    source.ocrMode = .model
                    try database.updatePipelineState(source)
                }
                let started = Date()
                let ready = await ingest([source.id], ingestor: ingestor)
                try? await Task.sleep(for: .seconds(2))
                sampler.cancel()
                for source in ready {
                    print(
                        String(
                            format: "NOTEBOOK INGEST: %@ %@ in %.1fs, %d pp, %d tok",
                            source.title, source.status.rawValue,
                            Date().timeIntervalSince(started), source.pageCount,
                            source.tokenCount))
                    if readsWithModel {
                        for block in try database.fetchBlocks(sourceID: source.id) {
                            print("\(block.page ?? 0) \(block.kind.rawValue): \(block.text)")
                        }
                    }
                }
                exit(ready.first?.status == .ready ? 0 : 1)
            } catch {
                print("NOTEBOOK INGEST FAILED: \(error)")
                exit(1)
            }
        }

        static func ingest(_ ids: [UUID], ingestor: NotebookIngestor) async -> [NotebookSource] {
            let finished = AsyncStream<NotebookSource>.makeStream()
            await ingestor.setHandler { event in
                switch event {
                case .ready(let source), .failed(let source):
                    finished.continuation.yield(source)
                case .updated(let source):
                    if ProcessInfo.processInfo.environment["LAMOMLX_NOTEBOOK_INGEST"] != nil {
                        print(
                            String(
                                format: "  status %@ %.2f", source.status.rawValue,
                                source.progress))
                    }
                }
            }
            for id in ids { await ingestor.enqueue(id) }
            var result: [NotebookSource] = []
            for await source in finished.stream {
                result.append(source)
                if source.status == .failed { print("  failed: \(source.error ?? "?")") }
                if result.count == ids.count { break }
            }
            return result
        }

        // MARK: - Fixtures

        static let report = """
            # Годовой отчёт компании «Северный ветер» за 2024 год

            ## Общие сведения

            Компания «Северный ветер» основана в 2011 году и производит ветрогенераторы малой мощности для северных регионов. Главный офис компании находится в Петрозаводске, производственная площадка — в Кондопоге.

            На 31 декабря 2024 года в компании работало 418 сотрудников, из них 126 инженеров. Годом ранее штат составлял 362 человека.

            ## Финансовые результаты

            Выручка за 2024 год составила 2,8 млрд рублей, что на 19 % больше, чем в 2023 году. Рост обеспечили поставки в Мурманскую область и экспорт в Казахстан.

            Операционные расходы выросли на 11 % и достигли 2,1 млрд рублей. Основная статья роста — закупка композитных лопастей.

            | Показатель | 2023 | 2024 |
            | --- | --- | --- |
            | Выручка, млрд ₽ | 2,35 | 2,8 |
            | Чистая прибыль, млн ₽ | 240 | 310 |

            ## Планы на 2025 год

            Компания планирует запустить вторую линию сборки в Кондопоге и сертифицировать модель СВ-30 для работы при температуре до −50 °C.
            """

        static let pdfPages = [
            (
                "Проект «Ладога»",
                "Проект «Ладога» — пилотная ветроэлектростанция мощностью 4,2 МВт на побережье Ладожского озера. Бюджет проекта составляет 7,5 млн евро, из них 40 % — средства регионального фонда развития.\n\nСтроительство началось в мае 2024 года. Завершение проекта запланировано на третий квартал 2026 года."
            ),
            (
                "Риски проекта",
                "Главные риски — обледенение лопастей и задержки поставок генераторов. Для снижения риска обледенения применяется подогрев кромок лопастей, разработанный инженерами компании."
            ),
        ]

        /// A two-page PDF with a real text layer and a bold heading per page.
        static func makePDF() -> Data {
            let data = NSMutableData()
            var box = CGRect(x: 0, y: 0, width: 595, height: 842)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                let context = CGContext(consumer: consumer, mediaBox: &box, nil)
            else { return Data() }
            let headingFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 20, nil)
            let bodyFont = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
            for (heading, body) in pdfPages {
                context.beginPDFPage(nil)
                let text = NSMutableAttributedString(
                    string: heading + "\n\n",
                    attributes: [NSAttributedString.Key(kCTFontAttributeName as String): headingFont])
                text.append(
                    NSAttributedString(
                        string: body,
                        attributes: [NSAttributedString.Key(kCTFontAttributeName as String): bodyFont]))
                let framesetter = CTFramesetterCreateWithAttributedString(text)
                let path = CGPath(rect: box.insetBy(dx: 60, dy: 70), transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
                CTFrameDraw(frame, context)
                context.endPDFPage()
            }
            context.closePDF()
            return data as Data
        }
    #endif
}
