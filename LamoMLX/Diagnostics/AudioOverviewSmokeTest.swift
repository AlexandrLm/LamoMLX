import Foundation

/// Makes an audio overview of one file with a real model and voice and prints
/// the script with its times. DEBUG only.
///
///     LAMOMLX_AUDIO_SOURCE=/path/file.md LAMOMLX_AUDIO_OUT=/path/out.m4a \
///       LamoMLX.app/Contents/MacOS/LamoMLX --audio-overview-smoke-test
enum AudioOverviewSmokeTest {
    static func run() async {
        #if DEBUG
            setvbuf(stdout, nil, _IONBF, 0)
            let environment = ProcessInfo.processInfo.environment
            guard let input = environment["LAMOMLX_AUDIO_SOURCE"],
                let output = environment["LAMOMLX_AUDIO_OUT"]
            else {
                print("AUDIO OVERVIEW FAILED: set LAMOMLX_AUDIO_SOURCE and LAMOMLX_AUDIO_OUT")
                exit(2)
            }
            let variant = InferenceEngine.smokeVariant() ?? ModelCatalog.defaultVariant
            guard ModelLibrary().isDownloaded(variant) else {
                print("AUDIO OVERVIEW FAILED: \(variant.id) is not downloaded")
                exit(2)
            }
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("audio-smoke-\(UUID().uuidString)", isDirectory: true)
            do {
                let database = try NotebookDatabase(directory: directory)
                let notebook = Notebook(
                    title: environment["LAMOMLX_AUDIO_TITLE"] ?? "Проверка")
                try database.insert(notebook)
                let index = NotebookVectorIndex(database: database)
                let ingestor = NotebookIngestor(database: database, vectorIndex: index)
                let source = try SourceImporter.importFile(
                    URL(fileURLWithPath: input), notebookID: notebook.id, database: database)
                let ready = await NotebookSmokeTest.ingest([source.id], ingestor: ingestor)
                let materials = try await AudioOverviewController.materials(
                    ready, database: database)
                let chapters = AudioOverviewWriter.chapters(materials)
                let language = AudioOverviewWriter.language(of: materials)
                print("AUDIO OVERVIEW: \(chapters.count) chapters, language \(language)")

                let started = Date()
                func elapsed() -> String {
                    String(format: "%.1fs", Date().timeIntervalSince(started))
                }
                let engine = InferenceEngine()
                try await engine.load(
                    model: variant, settings: variant.adaptedSettings(.defaults), history: [],
                    progress: { _ in })
                print("  model loaded at \(elapsed())")
                let lines = try await AudioOverviewWriter(engine: engine).script(
                    title: notebook.title, chapters: chapters, language: language,
                    progress: { print("  chapter \($0) written") })
                print("  script written at \(elapsed())")
                let narrator = try await SupertonicNarrator(language: language) { _ in }
                print("  voice ready at \(elapsed())")
                let url = URL(fileURLWithPath: output)
                try? FileManager.default.removeItem(at: url)
                let result = try await AudioOverviewRecorder(narrator: narrator).record(
                    lines, to: url, progress: { _ in })
                print("  recorded at \(elapsed())")
                for line in result.lines {
                    print(
                        String(format: "  %6.1f–%5.1f ", line.start, line.end)
                            + "\(line.speaker.rawValue): \(line.text)")
                }
                // The transcript next to the recording, as the demo mode reads it.
                try JSONEncoder().encode(
                    AudioOverview(
                        language: language, modelID: variant.id, sourceIDs: [],
                        lines: result.lines, duration: result.duration)
                ).write(to: url.deletingPathExtension().appendingPathExtension("json"))
                let player = AudioOverviewPlayer()
                try player.open(url, title: notebook.title)
                try? FileManager.default.removeItem(at: directory)
                guard abs(player.duration - result.duration) < 0.5 else {
                    print("AUDIO OVERVIEW FAILED: file \(player.duration)s, lines \(result.duration)s")
                    exit(1)
                }
                print(String(format: "AUDIO OVERVIEW OK: %.1fs of sound", result.duration))
                exit(0)
            } catch {
                print("AUDIO OVERVIEW FAILED: \(error)")
                exit(1)
            }
        #endif
    }
}
